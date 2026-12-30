import 'dart:async';

import 'design_tokens.dart';

import 'dart:convert';
import 'dart:io';

import 'package:archipelago/src/rust/api/simple.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_ohos/src/ohos_first_frame.dart';

import 'dm_cache.dart';
import 'android_video_surface.dart';
import 'app_page_route_tracker.dart';
import 'bilibili_comment_emote.dart';
import 'bilibili_comment_actions.dart';
import 'comment_prefetch.dart';
import 'bilibili_comment_media.dart';
import 'douyin_emoji.dart';
import 'glass.dart';
import 'search_discovery.dart';
import 'session.dart';
import 'page_route_observer.dart';
import 'playback_gate.dart';
import 'playback_readiness.dart';
import 'playback_trace.dart';
import 'settings.dart';
import 'startup_priority.dart';
import 'video_cache_service.dart';
import 'video_player_pool.dart';
import 'video_view_type.dart';
import 'video_stats.dart';
import 'favorites.dart';
import 'feed_cache.dart';

const bool _useDummyPreloadSurface = bool.fromEnvironment(
  'OHOS_DUMMY_PRELOAD',
  defaultValue: false,
);

const MethodChannel _videoSpeedBoostChannel = MethodChannel(
  'tomuch/video_boost',
);

const MethodChannel _hapticChannel = MethodChannel('tomuch/haptics');

Future<void> _selectionHaptic() async {
  if (Platform.operatingSystem == 'ohos') {
    try {
      await _hapticChannel.invokeMethod<void>('selectionClick');
      return;
    } catch (_) {}
  }
  await HapticFeedback.selectionClick();
}

Future<void> _lightImpactHaptic() async {
  if (Platform.operatingSystem == 'ohos') {
    try {
      await _hapticChannel.invokeMethod<void>('lightImpact');
      return;
    } catch (_) {}
  }
  await HapticFeedback.lightImpact();
}

/// HAP preloads no previous page. On the texture feed a behind-page AVPlayer
/// keeps a texture surface alive and contends with the active video; measured
/// 10-swipe stress runs improved from ~77% to ~97% active-page first frames
/// after removing it. Back-swipes prepare the previous page on demand.
int _feedPreloadBehind(int ahead) {
  if (ahead <= 0) return 0;
  return Platform.operatingSystem == 'ohos' ? 0 : ahead;
}

Future<void> _notifyVideoSpeedBoost(bool begin, [double base = 1.0]) async {
  if (!Platform.isAndroid) return;
  try {
    await _videoSpeedBoostChannel.invokeMethod<void>(
      begin ? 'begin' : 'end',
      begin ? base : null,
    );
  } catch (_) {
    // Older builds / non-Android platforms do not need the hold hint.
  }
}

/// Raw-pointer fallback for a long press that starts while the PageView is
/// still snapping after a swipe. The long-press gesture recognizer loses to
/// the PageView drag recognizer in that window, so no ReelView receives
/// onLongPressStart; a listener still gets the raw pointers. This only fires
/// when no ReelView long press already took ownership, and it routes the boost
/// to the currently active video rather than the page under the finger.
class _FeedHoldFallback extends StatefulWidget {
  const _FeedHoldFallback({required this.child, this.physics, this.controller});

  final Widget child;
  final _DouyinPageScrollPhysics? physics;
  final PageController? controller;

  @override
  State<_FeedHoldFallback> createState() => _FeedHoldFallbackState();
}

class _FeedHoldFallbackState extends State<_FeedHoldFallback> {
  static const _holdDelay = Duration(milliseconds: 620);

  int? _pointer;
  Offset? _start;
  Timer? _timer;
  _ReelViewState? _target;
  int? _dragPointer;
  Offset? _dragStart;
  double _dragViewport = 0;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _pointerDown(PointerDownEvent event) {
    // Always start a fresh drag snapshot. A missed pointer-up must never leave
    // the previous swipe's direction/start page driving the next snap.
    _dragPointer = event.pointer;
    _dragStart = event.position;
    _dragViewport = MediaQuery.sizeOf(context).height;
    final controller = widget.controller;
    final physics = widget.physics;
    if (physics != null) {
      physics.dragState.pointerProgress = 0;
      if (controller != null && controller.hasClients) {
        physics.dragState.startPage =
            controller.page ?? controller.initialPage.toDouble();
      }
    }
    if (_pointer != null) return;
    final width = MediaQuery.sizeOf(context).width;
    final x = event.position.dx;
    if (x > width * 0.2 && x < width * 0.8) return;
    _pointer = event.pointer;
    _start = event.position;
    _timer = Timer(_holdDelay, _fire);
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer == _dragPointer &&
        _dragStart != null &&
        _dragViewport > 0) {
      final offset = event.position - _dragStart!;
      if (offset.dy.abs() > offset.dx.abs()) {
        widget.physics?.dragState.pointerProgress = -offset.dy / _dragViewport;
      }
    }
    if (event.pointer != _pointer || _start == null) return;
    if (_target != null) {
      _target!._updateSpeedBoostDragFromExternal(
        event.position.dy - _start!.dy,
      );
      return;
    }
    if ((event.position - _start!).distance > 22) {
      _cancel();
    }
  }

  void _fire() {
    _timer = null;
    if (_pointer == null) return;
    final target = _currentActiveVideoReelState();
    if (target == null) return;
    _target = target;
    target._beginSpeedBoostFromExternal();
  }

  void _pointerUp(PointerUpEvent event) {
    if (event.pointer == _dragPointer) {
      _dragPointer = null;
      _dragStart = null;
    }
    if (event.pointer == _pointer) _finish();
  }

  void _pointerCancel(PointerCancelEvent event) {
    if (event.pointer == _dragPointer) {
      _dragPointer = null;
      _dragStart = null;
    }
    if (event.pointer == _pointer) _finish();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _pointer = null;
    _start = null;
  }

  void _finish() {
    _cancel();
    final target = _target;
    _target = null;
    target?._endSpeedBoostFromExternal();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _pointerDown,
      onPointerMove: _pointerMove,
      onPointerUp: _pointerUp,
      onPointerCancel: _pointerCancel,
      child: widget.child,
    );
  }
}

/// Short-video paging tuned to match Douyin: a drag of 9% of the viewport
/// commits to the next page, a fast flick needs only 4%, and the release snaps
/// with a short critically-damped spring instead of waiting for 50%.
/// The drag start page is shared across physics clones so a small downward drag
/// resolves to the previous page rather than to the nearest page.
class _DouyinPageDragState {
  double? startPage;
  double pointerProgress = 0;
}

class _DouyinPageScrollPhysics extends PageScrollPhysics {
  const _DouyinPageScrollPhysics({super.parent, required this.dragState});

  final _DouyinPageDragState dragState;

  static const double distanceThreshold = 0.09;
  static const double fastDistanceThreshold = 0.04;
  static const double flingVelocity = 420;
  static final SpringDescription _snapSpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 520.0,
        ratio: 1.0,
      );

  @override
  _DouyinPageScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _DouyinPageScrollPhysics(
      parent: buildParent(ancestor),
      dragState: dragState,
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    final viewport = position.viewportDimension;
    if (viewport <= 0) {
      return super.createBallisticSimulation(position, velocity);
    }
    final page = position.pixels / viewport;
    final pointerDelta = dragState.pointerProgress;
    final delta = page - (dragState.startPage ?? page.roundToDouble());
    final dragDelta = pointerDelta == 0 ? delta : pointerDelta;
    var target = page.roundToDouble();
    final distanceTrigger = dragDelta.abs() >= distanceThreshold;
    final flickTrigger =
        dragDelta.abs() >= fastDistanceThreshold &&
        velocity.abs() >= flingVelocity;
    if (distanceTrigger || flickTrigger) {
      // page is the visual page position at release; direction comes from the
      // finger, so a small downward drag from page N lands on N-1 even when
      // the PageView position is already closer to N.
      target = dragDelta > 0
          ? page.floorToDouble() + 1
          : page.ceilToDouble() - 1;
    }
    final targetPixels = (target * viewport).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((targetPixels - position.pixels).abs() < 0.5) return null;
    return ScrollSpringSimulation(
      _snapSpring,
      position.pixels,
      targetPixels,
      velocity,
      tolerance: toleranceFor(position),
    );
  }
}

final Set<_ReelViewState> _activeReelStates = <_ReelViewState>{};

_ReelViewState? _currentActiveVideoReelState() {
  _ReelViewState? candidate;
  for (final state in _activeReelStates) {
    if (state.mounted &&
        state.widget.active &&
        !state.widget.entry.isLive &&
        !state._pageRouteCovered) {
      candidate = state;
    }
  }
  return candidate;
}

double _rootBottomInset(BuildContext context) =>
    MediaQueryData.fromView(View.of(context)).viewPadding.bottom;

const _bilibiliVideoUA =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const _douyinVideoUA =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36';

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

String _text(dynamic value) => value == null ? '' : value.toString();

List<String> _hashtagsFromText(String text) {
  final result = <String>[];
  final seen = <String>{};
  for (final match in RegExp(r'#([^\s#]+)').allMatches(text)) {
    final tag = (match.group(1) ?? '').trim();
    if (tag.isNotEmpty && seen.add(tag)) result.add(tag);
  }
  return result;
}

List<String> _tagsFromItem(Map<String, dynamic> item) {
  final raw = item['tags'];
  if (raw is List) {
    final tags = raw
        .whereType<Object>()
        .map((value) => value.toString().trim())
        .where((value) => value.isNotEmpty)
        .toList();
    if (tags.isNotEmpty) return tags;
  }
  return _hashtagsFromText(_text(item['title']));
}

String _orientationFromSize(int width, int height) {
  if (width <= 0 || height <= 0 || width == height) return '';
  return width > height ? 'landscape' : 'portrait';
}

FeedSource _feedSourceFromSetting(String value) {
  switch (value) {
    case 'douyin':
      return FeedSource.douyin;
    case 'bilibili':
      return FeedSource.bilibili;
    default:
      return FeedSource.mix;
  }
}

String _normalizeUrl(String raw) {
  if (raw.startsWith('//')) return 'https:$raw';
  if (raw.startsWith('http://')) {
    return raw.replaceFirst('http://', 'https://');
  }
  return raw;
}

Map<String, String> _imageHeaders(String platform) {
  return platform == 'bilibili'
      ? const {'Referer': 'https://www.bilibili.com/'}
      : const {'Referer': 'https://www.douyin.com/'};
}

Map<String, String> _videoHeaders(String platform) {
  return platform == 'bilibili'
      ? const {
          'Referer': 'https://www.bilibili.com/',
          'User-Agent': _bilibiliVideoUA,
        }
      : const {
          'Referer': 'https://www.douyin.com/',
          'User-Agent': _douyinVideoUA,
        };
}

bool _needsDouyinResolve(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return true;
  final host = uri.host.toLowerCase();
  // Quality-specific bit_rate URLs are already signed CDN URLs. Sending them
  // through the redirect resolver adds a Range request that these hosts
  // reject with 403, so let the player fetch them directly.
  if (host.contains('douyinvod.com') || uri.path.contains('/video/tos/')) {
    return false;
  }
  return uri.path.contains('/aweme/v1/play') ||
      host.contains('douyin.com') ||
      host.contains('iesdouyin.com');
}

String _formatCount(int value) {
  if (value <= 0) return '0';
  if (value < 1000) return '$value';
  String unit(double v) {
    final text = v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  if (value >= 1000000000) return '${unit(value / 1000000000)}b';
  if (value >= 1000000) return '${unit(value / 1000000)}m';
  return '${unit(value / 1000)}k';
}

String _shortError(Object error) {
  final line = error.toString().split('\n').first;
  return line.length > 180 ? '${line.substring(0, 180)}…' : line;
}

String _relativeTime(int seconds) {
  if (seconds <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  final now = DateTime.now();
  final diff = now.difference(time);
  if (diff.isNegative || diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
  String two(int value) => value.toString().padLeft(2, '0');
  final clock = '${two(time.hour)}:${two(time.minute)}';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(time.year, time.month, time.day);
  final dayDiff = today.difference(day).inDays;
  if (dayDiff == 0) return clock;
  if (dayDiff == 1) return '昨天$clock';
  if (dayDiff > 1 && dayDiff < 7) return '$dayDiff天前';
  final year = time.year.toString();
  final month = two(time.month);
  final dayOfMonth = two(time.day);
  if (time.year == now.year) return '$month-$dayOfMonth';
  return '$year-$month-$dayOfMonth';
}

String _commentMetaText(CommentData comment) {
  final time = _relativeTime(comment.ctime);
  final region = comment.region.trim();
  if (time.isEmpty) return region;
  if (region.isEmpty) return time;
  return '$time · $region';
}

String _commentSearchQuery(ReelEntry item) {
  for (final raw in item.tags) {
    final tag = raw.trim().replaceFirst(RegExp(r'^#+'), '').trim();
    if (tag.isNotEmpty) return tag;
  }
  return item.title.trim();
}

Future<void> showCommentsSheet(BuildContext context, ReelEntry item) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierColor: AppColors.black.withValues(alpha: 0.5),
    backgroundColor: AppColors.transparent,
    builder: (sheetContext) =>
        _sheetFrame(sheetContext, CommentsSheet(item: item)),
  );
}

Future<void> showRepliesSheet(
  BuildContext context,
  ReelEntry item,
  CommentData root,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierColor: AppColors.black.withValues(alpha: 0.5),
    backgroundColor: AppColors.transparent,
    builder: (sheetContext) =>
        _sheetFrame(sheetContext, RepliesSheet(item: item, root: root)),
  );
}

Widget _sheetFrame(BuildContext context, Widget child) {
  final bottom = MediaQuery.viewInsetsOf(context).bottom;
  return Padding(
    padding: EdgeInsets.only(bottom: bottom),
    child: SafeArea(
      top: false,
      bottom: false,
      child: FractionallySizedBox(
        heightFactor: 0.64,
        alignment: Alignment.bottomCenter,
        child: GlassPanel(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.sheetLarge),
          ),
          blur: 30,
          child: child,
        ),
      ),
    ),
  );
}

Widget _glassCommentComposer({
  required BuildContext context,
  required TextEditingController controller,
  required String hint,
  required bool canSend,
  required bool sending,
  required VoidCallback onSend,
  VoidCallback? onPickImage,
  FocusNode? focusNode,
  VoidCallback? onLogin,
  List<String> mentions = const [],
  bool isDouyin = false,
}) {
  final theme = Theme.of(context);
  final toolStyle = IconButton.styleFrom(
    minimumSize: const Size(AppLayout.touchTarget, AppLayout.touchTarget),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
  );
  const toolConstraints = BoxConstraints.tightFor(
    width: AppLayout.touchTarget,
    height: AppLayout.touchTarget,
  );
  // FeedPage lives inside HomeShell's Scaffold; when the app tab bar is hidden
  // with extendBody the inherited MediaQuery can still have zero bottom
  // padding on Android, so use the root view padding as the safe-area base.
  final rootBottom = MediaQueryData.fromView(View.of(context))
      .viewPadding
      .bottom;
  final keyboard = MediaQuery.viewInsetsOf(context).bottom;
  final bottomInset = keyboard > 0 ? 0.0 : rootBottom;
  if (!canSend) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 0),
          child: Row(
            children: [
              Expanded(child: AppInlineNotice(message: hint, compact: true)),
              if (onLogin != null)
                TextButton(
                  onPressed: onLogin,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text('去登录'),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 6, 8, 10 + bottomInset),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(AppRadius.xxl),
                      border: Border.all(
                        color: AppColors.white.withValues(alpha: 0.10),
                        width: 0.8,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: const TextField(
                      enabled: false,
                      minLines: 1,
                      maxLines: 4,
                      style: TextStyle(color: AppColors.white60),
                      decoration: InputDecoration(
                        hintText: '登录后可发送',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 11),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: '发送',
                  onPressed: null,
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.white12,
                    foregroundColor: AppColors.textTertiary,
                    shape: const CircleBorder(),
                  ),
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
  return SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(12, 6, 8, 10 + bottomInset),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(AppRadius.xxl),
                border: Border.all(
                  color: AppColors.white.withValues(alpha: 0.12),
                  width: 0.8,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                style: const TextStyle(color: AppColors.white),
                minLines: 1,
                maxLines: 4,
                decoration: InputDecoration(
                  hintText: hint,
                  hintMaxLines: 1,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
          ),
          if (onPickImage != null) ...[
            const SizedBox(width: 2),
            IconButton(
              tooltip: '添加图片',
              style: toolStyle,
              constraints: toolConstraints,
              onPressed: sending ? null : onPickImage,
              icon: const Icon(
                Icons.image_outlined,
                color: AppColors.white70,
                size: AppIconSize.lg,
              ),
            ),
          ],
          const SizedBox(width: 2),
          IconButton(
            tooltip: '提及',
            style: toolStyle,
            constraints: toolConstraints,
            onPressed: () =>
                _showCommentMentionPicker(context, controller, mentions),
            icon: const Icon(
              Icons.alternate_email_rounded,
              color: AppColors.white70,
              size: AppIconSize.lg,
            ),
          ),
          const SizedBox(width: 2),
          IconButton(
            tooltip: '表情',
            style: toolStyle,
            constraints: toolConstraints,
            onPressed: () => _showCommentEmojiPicker(
              context,
              controller,
              isDouyin: isDouyin,
            ),
            icon: const Icon(
              Icons.emoji_emotions_outlined,
              color: AppColors.white70,
              size: AppIconSize.lg,
            ),
          ),
          const SizedBox(width: 2),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final hasText = value.text.trim().isNotEmpty;
              if (!hasText && !sending) return const SizedBox.shrink();
              final enabled = canSend && !sending && hasText;
              return IconButton(
                tooltip: '发送',
                onPressed: enabled ? onSend : null,
                style: IconButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: theme.colorScheme.onPrimary,
                  disabledBackgroundColor: AppColors.white12,
                  shape: const CircleBorder(),
                  minimumSize: const Size(44, 44),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                constraints: const BoxConstraints.tightFor(
                  width: 44,
                  height: 44,
                ),
                icon: sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send),
              );
            },
          ),
        ],
      ),
    ),
  );
}

Future<void> _showCommentMentionPicker(
  BuildContext context,
  TextEditingController controller,
  List<String> mentions,
) async {
  final names = mentions
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toSet()
      .take(30)
      .toList();
  if (names.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('暂无可提及的用户'), duration: Duration(seconds: 2)),
    );
    return;
  }
  final name = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheetLarge),
      ),
    ),
    builder: (sheetContext) => SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        children: [
          const Text(
            '提及用户',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: AppTextSize.titleSmall,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final item in names)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.alternate_email_rounded,
                color: AppColors.white70,
              ),
              title: Text(
                '@$item',
                style: const TextStyle(color: AppColors.textPrimary),
              ),
              onTap: () => Navigator.of(sheetContext).pop(item),
            ),
        ],
      ),
    ),
  );
  if (name == null) return;
  final selection = controller.selection;
  final text = controller.text;
  final start = selection.isValid ? selection.start : text.length;
  final end = selection.isValid ? selection.end : text.length;
  final insert = '@$name ';
  final next = text.replaceRange(start, end, insert);
  controller.value = TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: start + insert.length),
  );
}

Future<void> _showCommentEmojiPicker(
  BuildContext context,
  TextEditingController controller, {
  bool isDouyin = false,
}) async {
  final emoji = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheetLarge),
      ),
    ),
    builder: (_) => _CommentEmojiSheet(isDouyin: isDouyin),
  );
  if (emoji == null) return;
  final selection = controller.selection;
  final text = controller.text;
  final start = selection.isValid ? selection.start : text.length;
  final end = selection.isValid ? selection.end : text.length;
  final next = text.replaceRange(start, end, emoji);
  controller.value = TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: start + emoji.length),
  );
}

class _CommentEmojiSheet extends StatefulWidget {
  const _CommentEmojiSheet({required this.isDouyin});

  final bool isDouyin;

  @override
  State<_CommentEmojiSheet> createState() => _CommentEmojiSheetState();
}

class _CommentEmojiSheetState extends State<_CommentEmojiSheet> {
  static const _emojis = [
    '😀',
    '😂',
    '😍',
    '😭',
    '😅',
    '🤔',
    '👍',
    '👏',
    '❤️',
    '🔥',
    '🎉',
    '🙏',
  ];

  List<BilibiliCommentEmotePackage> _packages = const [];
  bool _loading = false;
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    if (BilibiliSession.isLoggedIn) {
      unawaited(_loadBilibili());
    }
  }

  Future<void> _loadBilibili() async {
    setState(() => _loading = true);
    final packages = await loadBilibiliCommentEmotes();
    if (!mounted) return;
    setState(() {
      _packages = packages;
      _loading = false;
      _selected = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selectedPackage = _packages.isEmpty
        ? null
        : _packages[_selected.clamp(0, _packages.length - 1)];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.58,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Text(
                '插入表情',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: AppTextSize.titleSmall,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final item in _emojis)
                    InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.xs),
                      onTap: () => Navigator.of(context).pop(item),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: Text(
                            item,
                            style: const TextStyle(fontSize: 24),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (widget.isDouyin) ...[
                const SizedBox(height: AppSpacing.sm),
                const Divider(height: 1, color: AppColors.white12),
                const SizedBox(height: AppSpacing.sm),
                const Text(
                  '抖音表情',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: AppTextSize.bodySmall,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final entry
                        in kDouyinBuiltinEmojis.entries
                            .where((entry) => entry.key.startsWith('['))
                            .take(80))
                      InkWell(
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                        onTap: () => Navigator.of(context).pop(entry.key),
                        child: SizedBox(
                          width: AppLayout.touchTarget,
                          height: AppLayout.touchTarget,
                          child: Center(
                            child: Image.asset(
                              entry.value,
                              width: 34,
                              height: 34,
                              errorBuilder: (_, _, _) => Text(
                                entry.key,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 10),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (!widget.isDouyin && BilibiliSession.isLoggedIn) ...[
                const SizedBox(height: AppSpacing.sm),
                const Divider(height: 1, color: AppColors.white12),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    const Text(
                      'B站表情',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: AppTextSize.bodySmall,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_loading) ...[
                      const SizedBox(width: AppSpacing.sm),
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ],
                  ],
                ),
                if (!_loading && _packages.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < _packages.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(
                              right: AppSpacing.xs,
                            ),
                            child: ChoiceChip(
                              label: Text(_packages[i].name),
                              selected: i == _selected,
                              onSelected: (_) => setState(() => _selected = i),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  if (selectedPackage != null)
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        for (final emote in selectedPackage.emotes)
                          InkWell(
                            borderRadius: BorderRadius.circular(AppRadius.xs),
                            onTap: () => Navigator.of(context).pop(emote.text),
                            child: SizedBox(
                              width: AppLayout.touchTarget,
                              height: AppLayout.touchTarget,
                              child: Center(
                                child: Image.network(
                                  emote.url,
                                  width: 34,
                                  height: 34,
                                  headers: const {
                                    'Referer': 'https://www.bilibili.com/',
                                  },
                                  errorBuilder: (_, _, _) => Text(
                                    emote.text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                ] else if (!_loading)
                  const Padding(
                    padding: EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      '暂无 B站表情，可能登录态或网络不可用',
                      style: TextStyle(fontSize: AppTextSize.label),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentHeaderButton extends StatelessWidget {
  const _CommentHeaderButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: label,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: AppLayout.touchTarget,
            height: AppLayout.touchTarget,
            child: Center(
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.white.withValues(alpha: 0.07),
                  border: Border.all(
                    color: AppColors.white.withValues(alpha: 0.12),
                    width: 0.8,
                  ),
                ),
                child: Icon(icon, color: AppColors.white, size: AppIconSize.lg),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
                tooltip: '关闭',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class ReelEntry {
  ReelEntry({
    required this.platform,
    required this.id,
    required this.aid,
    this.cid = 0,
    this.directVideoUrlAt = 0,
    required this.title,
    required this.authorName,
    required this.authorAvatar,
    required this.authorId,
    this.authorUid = '',
    required this.authorFollowed,
    required this.cover,
    required this.directVideoUrl,
    required this.likeCount,
    required this.commentCount,
    required this.shareCount,
    required this.liked,
    required this.likeStateKnown,
    this.tags = const [],
    this.category = '',
    this.contentType = 'video',
    this.description = '',
    this.orientation = '',
    this.durationMs = 0,
    this.selectedQualityQn = 0,
    this.selectedQualityGear = '',
    this.publishedAt = 0,
    this.mutualFollow = false,
    this.liveData,
  });

  final String platform;
  final String id;
  int aid;
  int cid;
  int directVideoUrlAt;
  final String title;
  final String authorName;
  final String authorAvatar;
  final String authorId;
  final String authorUid;
  bool authorFollowed;
  final String cover;
  String? directVideoUrl;
  int likeCount;
  int commentCount;
  int shareCount;
  bool liked;
  bool likeStateKnown;
  List<String> tags;
  String category;
  String contentType;
  String description;
  String orientation;
  int durationMs;
  int selectedQualityQn;
  String selectedQualityGear;
  int publishedAt;
  bool mutualFollow;
  Map<String, dynamic>? liveData;

  bool get isLive => contentType == 'live' || liveData != null;

  bool get isDouyin => platform == 'douyin';

  VideoStatInfo toStatInfo() => VideoStatInfo(
    platform: platform,
    id: id,
    title: title,
    author: authorName,
    tags: tags,
    category: category,
    contentType: contentType,
    orientation: orientation,
    durationMs: durationMs,
  );

  Map<String, dynamic> toCacheJson() => {
    'platform': platform,
    'id': id,
    'aid': aid,
    'cid': cid,
    'video_url_at': directVideoUrlAt,
    'title': title,
    'author_name': authorName,
    'author_avatar': authorAvatar,
    'author_id': authorId,
    'author_uid': authorUid,
    'follow_status': authorFollowed ? 1 : 0,
    'cover': cover,
    'video_url': directVideoUrl,
    'like_count': likeCount,
    'comment_count': commentCount,
    'share_count': shareCount,
    'liked': liked,
    'like_state_known': likeStateKnown,
    'tags': tags,
    'category': category,
    'content_type': contentType,
    'description': description,
    'orientation': orientation,
    'duration_ms': durationMs,
    'selected_quality_qn': selectedQualityQn,
    'selected_quality': selectedQualityGear,
    'published_at': publishedAt,
    'mutual_follow': mutualFollow,
    'live': liveData,
  };

  factory ReelEntry.fromBilibili(Map<String, dynamic> item) {
    final owner = (item['owner'] as Map?)?.cast<String, dynamic>() ?? const {};
    final stat = (item['stat'] as Map?)?.cast<String, dynamic>() ?? const {};
    return ReelEntry(
      platform: 'bilibili',
      id: _text(item['bvid']),
      aid: _asInt(item['id']),
      cid: _asInt(item['cid']),
      title: _text(item['title']),
      authorName: _text(owner['name']),
      authorAvatar: _normalizeUrl(_text(owner['face'])),
      authorId: _text(owner['mid']),
      authorFollowed: _asInt(item['is_followed']) == 1,
      cover: _normalizeUrl(_text(item['pic'])),
      directVideoUrl: null,
      likeCount: _asInt(stat['like']),
      commentCount: _asInt(stat['reply']),
      shareCount: _asInt(stat['share']),
      liked: false,
      likeStateKnown: false,
      tags: _hashtagsFromText(_text(item['title'])),
      category: '',
      contentType: 'video',
      description: _text(item['desc']),
      durationMs: _asInt(item['duration']) * 1000,
    );
  }

  factory ReelEntry.fromDouyin(Map<String, dynamic> item) {
    return ReelEntry(
      platform: 'douyin',
      id: _text(item['id']),
      aid: 0,
      title: _text(item['title']),
      authorName: _text(item['author_name']),
      authorAvatar: _normalizeUrl(_text(item['author_avatar'])),
      authorId: _text(item['author_id']),
      authorUid: _text(item['author_uid']),
      authorFollowed: _asInt(item['follow_status']) != 0,
      cover: _normalizeUrl(_text(item['cover'])),
      directVideoUrl: _normalizeUrl(_text(item['video_url'])),
      likeCount: _asInt(item['like_count']),
      commentCount: _asInt(item['comment_count']),
      shareCount: _asInt(item['share_count']),
      liked: item['liked'] == true,
      likeStateKnown: true,
      tags: _tagsFromItem(item),
      category: '',
      contentType: _text(item['content_type']).isEmpty
          ? 'video'
          : _text(item['content_type']),
      description: _text(item['description']).isNotEmpty
          ? _text(item['description'])
          : _text(item['desc']),
      orientation: _orientationFromSize(
        _asInt(item['width']),
        _asInt(item['height']),
      ),
      durationMs: _asInt(item['duration_ms']),
      selectedQualityGear: _text(item['selected_quality']),
      publishedAt: _asInt(item['create_time']),
      mutualFollow: item['mutual'] == true,
      liveData: (item['live'] as Map?)?.cast<String, dynamic>(),
    );
  }

  factory ReelEntry.fromNormalized(Map<String, dynamic> item) {
    final platform = _text(item['platform']);
    return ReelEntry(
      platform: platform,
      id: _text(item['id']),
      aid: _asInt(item['aid']),
      cid: _asInt(item['cid']),
      title: _text(item['title']),
      authorName: _text(item['author_name']),
      authorAvatar: _normalizeUrl(_text(item['author_avatar'])),
      authorId: _text(item['author_id']),
      authorUid: _text(item['author_uid']),
      authorFollowed: _asInt(item['follow_status']) != 0,
      cover: _normalizeUrl(_text(item['cover'])),
      directVideoUrl: item['video_url'] == null
          ? null
          : _normalizeUrl(_text(item['video_url'])),
      directVideoUrlAt: _asInt(item['video_url_at']),
      likeCount: _asInt(item['like_count']),
      commentCount: _asInt(item['comment_count']),
      shareCount: _asInt(item['share_count']),
      liked: item['liked'] == true,
      likeStateKnown: item['like_state_known'] == true,
      tags: _tagsFromItem(item),
      category: '',
      contentType: _text(item['content_type']).isEmpty
          ? 'video'
          : _text(item['content_type']),
      description: _text(item['description']).isNotEmpty
          ? _text(item['description'])
          : _text(item['desc']),
      orientation: _orientationFromSize(
        _asInt(item['width']),
        _asInt(item['height']),
      ),
      durationMs: _asInt(item['duration_ms']),
      selectedQualityQn: _asInt(item['selected_quality_qn']),
      selectedQualityGear: _text(item['selected_quality']),
      publishedAt: _asInt(item['published_at'] ?? item['create_time']),
      mutualFollow: item['mutual_follow'] == true || item['mutual'] == true,
      liveData: (item['live'] as Map?)?.cast<String, dynamic>(),
    );
  }
}

class PlaybackSpeedController {
  PlaybackSpeedController({double? initial})
    : speed = ValueNotifier<double>(initial ?? AppSettings.playbackSpeed.value),
      _fallback = initial ?? AppSettings.playbackSpeed.value {
    AppSettings.playbackSpeed.addListener(_onSettingChanged);
  }

  final ValueNotifier<double> speed;
  final ValueNotifier<bool> locked = ValueNotifier<bool>(false);
  double _fallback;

  void _onSettingChanged() {
    final next = AppSettings.playbackSpeed.value;
    _fallback = next;
    if (locked.value || (speed.value - next).abs() < 0.001) return;
    speed.value = next;
  }

  double get fallback => _fallback;

  void select(double value) {
    _fallback = value;
    locked.value = false;
    speed.value = value;
    AppSettings.setPlaybackSpeed(value);
  }

  void lock(double fallbackSpeed) {
    _fallback = fallbackSpeed;
    locked.value = true;
    speed.value = 2.0;
  }

  void unlock() {
    locked.value = false;
    speed.value = _fallback;
  }

  void dispose() {
    AppSettings.playbackSpeed.removeListener(_onSettingChanged);
    speed.dispose();
    locked.dispose();
  }
}

enum _LongPressSpeedAction { lock, unlock }

enum FeedSource { mix, douyin, bilibili }

class _FeedBatchResult {
  const _FeedBatchResult({
    required this.items,
    required this.hasMore,
    this.error,
  });

  final List<ReelEntry> items;
  final bool hasMore;
  final String? error;
}

class _FollowingPage {
  const _FollowingPage({
    required this.items,
    required this.hasMore,
    required this.next,
    this.error,
  });

  final List<ReelEntry> items;
  final bool hasMore;
  final String next;
  final String? error;
}

class _FollowingBatch {
  const _FollowingBatch({required this.items, this.error});

  final List<ReelEntry> items;
  final String? error;
}

class _FeedChannelBar extends StatelessWidget {
  const _FeedChannelBar({
    this.onMenu,
    this.onRecommend,
    this.onOpenFollowing,
    this.followingSelected = false,
    this.mutualOnly = false,
    this.onToggleMutualOnly,
    this.onOpenReading,
  });

  final VoidCallback? onMenu;
  final VoidCallback? onRecommend;
  final VoidCallback? onOpenFollowing;
  final bool followingSelected;
  final bool mutualOnly;
  final VoidCallback? onToggleMutualOnly;
  final VoidCallback? onOpenReading;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onMenu != null) ...[
          AppGlassIconButton(
            icon: Icons.menu_rounded,
            onTap: onMenu!,
            label: '菜单',
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
        _FeedChannelChip(
          label: '推荐',
          selected: !followingSelected,
          onTap: onRecommend,
        ),
        if (onOpenFollowing != null) ...[
          const SizedBox(width: AppSpacing.xxs),
          _FeedChannelChip(
            label: '关注',
            selected: followingSelected,
            onTap: onOpenFollowing,
          ),
        ],
        if (followingSelected && onToggleMutualOnly != null) ...[
          const SizedBox(width: AppSpacing.xxs),
          _FeedChannelChip(
            label: '仅互关',
            selected: mutualOnly,
            onTap: onToggleMutualOnly,
          ),
        ],
        if (onOpenReading != null) ...[
          const SizedBox(width: AppSpacing.xxs),
          _FeedChannelChip(label: '阅读', onTap: onOpenReading),
        ],
      ],
    );
  }
}

class _FeedChannelChip extends StatelessWidget {
  const _FeedChannelChip({
    required this.label,
    this.selected = false,
    this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: selected
            ? AppColors.primary.withValues(alpha: 0.28)
            : AppColors.black.withValues(alpha: 0.36),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(
          color: selected
              ? AppColors.primarySoft.withValues(alpha: 0.55)
              : AppColors.white.withValues(alpha: 0.16),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: selected ? AppColors.white : AppColors.white70,
          fontSize: AppTextSize.label,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
        ),
      ),
    );
    final target = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      child: Center(child: chip),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: target,
      ),
    );
  }
}

class FeedPage extends StatefulWidget {
  const FeedPage({
    super.key,
    this.active = true,
    this.onImmersiveChanged,
    this.onSearch,
    this.onMenu,
    this.onOpenReading,
    this.onOpenLogin,
    this.onOpenLive,
    this.refreshToken = 0,
  });

  final bool active;
  final int refreshToken;
  final ValueChanged<bool>? onImmersiveChanged;
  final Future<void> Function()? onSearch;
  final VoidCallback? onMenu;
  final VoidCallback? onOpenReading;
  final VoidCallback? onOpenLogin;
  final ValueChanged<Map<String, dynamic>>? onOpenLive;

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> {
  PageController _pageController = PageController();
  final _DouyinPageDragState _pageDragState = _DouyinPageDragState();
  late final _DouyinPageScrollPhysics _pagePhysics = _DouyinPageScrollPhysics(
    dragState: _pageDragState,
  );
  final _speedController = PlaybackSpeedController();
  final ValueNotifier<int> _activeIndex = ValueNotifier<int>(0);
  final ValueNotifier<int> _closeCommentsSignal = ValueNotifier<int>(0);
  final _items = <ReelEntry>[];
  final _seen = <String>{};
  int _current = 0;
  double? _feedDragStartY;
  int _feedDragStartMs = 0;
  bool _feedSwipeTriggered = false;
  int _biliBatch = 1;
  int _douyinBatch = 1;
  final _biliBuffer = <ReelEntry>[];
  final _douyinBuffer = <ReelEntry>[];
  String? _lastBatchError;
  String? _lastNotifiedBatchError;
  bool _hasNetworkContent = false;
  int _generation = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _biliHasMore = true;
  bool _douyinHasMore = true;
  bool _immersive = false;
  bool _commentsOpen = false;
  bool _cleanMode = false;
  bool _cleanHintVisible = false;
  bool _feedFullscreen = false;
  bool _feedChromeVisible = true;
  bool _followingChannel = AppSettings.homeFollowing.value;
  bool _followingLoading = false;
  bool _followingLoadingMore = false;
  bool _followingLoaded = false;
  bool _followingCommentsOpen = false;
  bool _followingMutualOnly = AppSettings.followingMutualOnly.value;
  bool _followingHasMoreBili = true;
  bool _followingHasMoreDouyin = true;
  String _followingBiliOffset = '';
  String _followingDouyinCursor = '0';
  final Set<String> _followingSeen = <String>{};
  final Map<String, bool> _followingMutualCache = <String, bool>{};
  String? _followingError;
  List<ReelEntry> _followingEntries = [];
  int _followingGeneration = 0;
  int _followingVersion = 0;
  final ValueNotifier<int> _followingCloseCommentsSignal = ValueNotifier<int>(
    0,
  );
  Timer? _cleanHintTimer;
  Timer? _feedChromeTimer;
  String? _error;
  FeedSource _source = _feedSourceFromSetting(AppSettings.source.value);
  int _qualityQn = AppSettings.qualityQn;
  int _preloadAhead = _effectivePreloadAllowed(AppSettings.preloadCount.value);
  bool _startupDecodeReady = false;
  bool _startupDecodePartial = false;
  Timer? _startupDecodeTimer;

  /// Fast-swipe profile: pre-render the next three pages on HAP (no behind
  /// page) and keep 800 KiB first chunks ahead. Preloading starts only after
  /// the active video's first frame.
  int get _preloadDecodeTarget => Platform.operatingSystem == 'ohos' ? 3 : 3;

  int get _decodeAhead {
    if (_preloadAhead <= 0) return 0;
    if (_startupDecodeReady) return _preloadDecodeTarget;
    return _startupDecodePartial ? 1 : 0;
  }

  static int _effectivePreloadAllowed(int requested) {
    // Network byte-prefetch window. HAP keeps a five-page fast-swipe runway.
    final clamped = requested.clamp(0, AppSettings.maxPreloadCount).toInt();
    if (Platform.operatingSystem == 'ohos' && clamped > 0 && clamped < 5) {
      return 5;
    }
    return clamped;
  }

  String get _cacheSource {
    // Revision suffix drops queues produced before platform ad markers were
    // filtered; old cached items do not carry enough metadata to remove them.
    final base =
        '${_source.name}${AppSettings.guestMode.value ? '_guest' : ''}_noads2';
    if (_source == FeedSource.bilibili) return base;
    return '${base}_${AppSettings.douyinOrientation.value}';
  }

  String? _mixFallbackMessage;
  Timer? _startupReadyTimer;
  bool _mixFallbackNoticeShown = false;

  @override
  void initState() {
    super.initState();
    _activeIndex.value = 0;
    AppSettings.source.addListener(_handleSourceSettingChanged);
    AppSettings.quality.addListener(_handleQualitySettingChanged);
    AppSettings.preloadCount.addListener(_handlePreloadSettingChanged);
    AppSettings.mixBiliRatio.addListener(_handleMixRatioSettingChanged);
    AppSettings.guestMode.addListener(_handleGuestModeChanged);
    AppSettings.douyinOrientation.addListener(_handleDouyinOrientationChanged);
    unawaited(_bootstrapFeed());
    if (_followingChannel && widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadFollowingChannel());
      });
    }
  }

  Future<void> _bootstrapFeed() async {
    PlaybackTrace.log('feed.bootstrap.start', {'source': _source.name});
    final cached = await FeedCache.load(
      _cacheSource,
      mixBiliRatio: _source == FeedSource.mix
          ? AppSettings.mixBiliRatio.value
          : null,
    );
    if (!mounted) return;
    if (cached.isNotEmpty) {
      final restored = cached
          .map(ReelEntry.fromNormalized)
          .where((entry) => entry.id.isNotEmpty)
          .toList();
      // Cached Bilibili play URLs expire quickly. Preloaded pages that keep a
      // stale URL fail initialization with a 2.5 s timeout, then retry when
      // they become active. Resolve a fresh URL for restored Bilibili items.
      // Keep restored play URLs (Douyin feed play_addr and Bilibili's last
      // resolved signed URL). A stale URL falls back to a fresh resolve; a
      // valid one avoids a multi-second API call in the fast-swipe path.
      if (restored.isNotEmpty) {
        setState(() {
          for (final entry in restored) {
            if (_seen.add('${entry.platform}:${entry.id}')) _items.add(entry);
          }
          _loading = false;
        });
        debugPrint('[feed] restored ${restored.length} cached items');
        PlaybackTrace.log('feed.bootstrap.restored', {
          'count': restored.length,
          'first': restored.first.platform + ':' + restored.first.id,
        });
        _startupDecodeTimer?.cancel();
        _startupDecodeTimer = Timer(const Duration(milliseconds: 450), () {
          if (!mounted || _startupDecodeReady || _startupDecodePartial) return;
          setState(() => _startupDecodePartial = true);
        });
        // Let the first active video get the initial network budget. The
        // startup gate has its own timeout, so a broken first item still lets
        // the feed refresh proceed.
        unawaited(
          StartupPriority.waitForFirstFrame().then((_) {
            if (!mounted) return;
            // While the active page resolves, pages 1-5 are URL-only warmers.
            // Once the first frame lands, promote pages 1-2 to pre-render.
            if (!_startupDecodeReady) {
              setState(() {
                _startupDecodeReady = true;
                _startupDecodePartial = false;
              });
              _startupDecodeTimer?.cancel();
            }
            unawaited(_loadMore());
          }),
        );
      } else {
        unawaited(_loadMore());
      }
    } else {
      debugPrint('[feed] no usable cache for $_cacheSource');
      if (mounted) {
        _startupDecodeReady = true;
        unawaited(_loadMore());
      }
    }
  }

  void _startStartupReadyWatch() {
    _startupReadyTimer?.cancel();
    var ticks = 0;
    _startupReadyTimer = Timer.periodic(const Duration(milliseconds: 250), (
      timer,
    ) {
      ticks++;
      if (!mounted ||
          !widget.active ||
          ticks > 40 ||
          _current != 0 ||
          _items.isEmpty) {
        timer.cancel();
        return;
      }
      if (!_pageController.hasClients) return;
      final active = _items.first;
      if (PlaybackReadiness.isReady(active.platform, active.id)) {
        timer.cancel();
        return;
      }
      int? ready;
      final limit = _decodeAhead < _items.length
          ? _decodeAhead
          : _items.length - 1;
      for (var i = 1; i <= limit; i++) {
        final entry = _items[i];
        if (PlaybackReadiness.isReady(entry.platform, entry.id)) {
          ready = i;
          break;
        }
      }
      if (ready == null) return;
      timer.cancel();
      PlaybackTrace.log('feed.startup_jump', {
        'from': 0,
        'to': ready,
        'entry': '${_items[ready].platform}:${_items[ready].id}',
      });
      _pageController.jumpToPage(ready);
    });
  }

  void _saveQueue() {
    final preload = AppSettings.preloadCount.value;
    if (_items.isEmpty) {
      unawaited(
        FeedCache.save(
          _cacheSource,
          const [],
          mixBiliRatio: _source == FeedSource.mix
              ? AppSettings.mixBiliRatio.value
              : null,
        ),
      );
      return;
    }
    // Keep a wider cold-start runway than the decode window. The player pool
    // only decodes three pages, but the next 16 feed entries should already
    // exist locally so a fast swipe right after launch never waits for the
    // feed refresh before it can even begin loading the next player.
    final keep = preload <= 0 ? 1 : (preload + 8 < 16 ? 16 : preload + 8);
    final start = _current.clamp(0, _items.length - 1).toInt();
    final end = (start + keep).clamp(start, _items.length).toInt();
    final queue = _items
        .sublist(start, end)
        .map((entry) => entry.toCacheJson())
        .toList();
    unawaited(
      FeedCache.save(
        _cacheSource,
        queue,
        mixBiliRatio: _source == FeedSource.mix
            ? AppSettings.mixBiliRatio.value
            : null,
      ),
    );
  }

  @override
  void dispose() {
    _startupReadyTimer?.cancel();
    _cleanHintTimer?.cancel();
    _feedChromeTimer?.cancel();
    AppSettings.source.removeListener(_handleSourceSettingChanged);
    AppSettings.quality.removeListener(_handleQualitySettingChanged);
    AppSettings.preloadCount.removeListener(_handlePreloadSettingChanged);
    AppSettings.mixBiliRatio.removeListener(_handleMixRatioSettingChanged);
    AppSettings.guestMode.removeListener(_handleGuestModeChanged);
    AppSettings.douyinOrientation.removeListener(
      _handleDouyinOrientationChanged,
    );
    if (_feedFullscreen) {
      unawaited(
        SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
      );
    }
    if (_cleanMode || _feedFullscreen) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    _followingGeneration++;
    _pageController.dispose();
    _speedController.dispose();
    _activeIndex.dispose();
    _closeCommentsSignal.dispose();
    _followingCloseCommentsSignal.dispose();
    super.dispose();
  }

  void _handleDouyinOrientationChanged() {
    if (!mounted) return;
    if (_source != FeedSource.bilibili) _refreshFeed();
    if (_followingChannel) {
      unawaited(_loadFollowingChannel(refresh: true));
    }
  }

  void _handleSourceSettingChanged() {
    final next = _feedSourceFromSetting(AppSettings.source.value);
    if (next != _source) _switchSource(next);
  }

  void _handleQualitySettingChanged() {
    final next = AppSettings.qualityQn;
    if (next == _qualityQn) return;
    // Keep the current feed/position. The new quality applies to videos loaded
    // afterwards (Bilibili resolves at load, Douyin at batch fetch).
    _qualityQn = next;
  }

  bool get _nativeVideoPager => false;

  void _selectFeedIndex(int index, {bool loadMore = true}) {
    if (!mounted || index < 0 || index >= _items.length || index == _current) {
      return;
    }
    _activeIndex.value = index;
    setState(() => _current = index);
    _saveQueue();
    if (loadMore && index >= _items.length - 6) _loadMore();
  }

  Future<void> _advanceToNext() async {
    if (!mounted || _commentsOpen) return;
    var next = _current + 1;
    if (next >= _items.length) {
      await _loadMore();
      if (!mounted) return;
      next = _current + 1;
    }
    if (next >= _items.length) return;
    if (_nativeVideoPager) {
      _selectFeedIndex(next, loadMore: false);
      return;
    }
    if (!_pageController.hasClients) return;
    await _pageController.animateToPage(
      next,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _advanceToPrevious() async {
    if (!mounted || _commentsOpen || _current <= 0) return;
    if (_nativeVideoPager) {
      _selectFeedIndex(_current - 1, loadMore: false);
      return;
    }
    if (!_pageController.hasClients) return;
    await _pageController.animateToPage(
      _current - 1,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _showPrevious() {
    unawaited(_advanceToPrevious());
  }

  void _handlePreloadSettingChanged() {
    final next = _effectivePreloadAllowed(AppSettings.preloadCount.value);
    if (next == _preloadAhead) return;
    setState(() => _preloadAhead = next);
  }

  void _handleGuestModeChanged() {
    if (!mounted) return;
    _refreshFeed();
  }

  void _handleMixRatioSettingChanged() {
    if (!mounted || _source != FeedSource.mix) return;
    _mixFallbackMessage = null;
    _mixFallbackNoticeShown = false;
    _refreshFeed();
  }

  void _showMixFallbackIfNeeded() {
    if (!mounted || !widget.active) return;
    final message = _mixFallbackMessage;
    if (message == null || _mixFallbackNoticeShown) return;
    _mixFallbackNoticeShown = true;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  void _notifyPartialBatchError() {
    final error = _lastBatchError;
    if (error == null) {
      _lastNotifiedBatchError = null;
      return;
    }
    if (!mounted || !widget.active || _items.isEmpty) return;
    if (error == _lastNotifiedBatchError) return;
    _lastNotifiedBatchError = error;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _hasNetworkContent ? '部分来源加载失败，已保留当前内容' : '网络加载失败，当前显示已保存内容',
          ),
          duration: const Duration(seconds: 3),
          action: SnackBarAction(
            label: '重试',
            onPressed: () {
              if (mounted) unawaited(_loadMore());
            },
          ),
        ),
      );
    });
  }

  void _handleImmersiveChanged(bool hidden) {
    if (_immersive == hidden) return;
    setState(() => _immersive = hidden);
    _notifyImmersive();
  }

  void _handleCleanModeChanged(bool clean) {
    if (clean == _cleanMode) return;
    if (clean && _commentsOpen) return;
    if (clean && _feedFullscreen) unawaited(_exitFeedFullscreen());
    _cleanHintTimer?.cancel();
    setState(() {
      _cleanMode = clean;
      _cleanHintVisible = clean;
    });
    if (clean) {
      _cleanHintTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _cleanHintVisible = false);
      });
    }
    _notifyImmersive();
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        clean ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      ),
    );
  }

  void _notifyImmersive() {
    widget.onImmersiveChanged?.call(
      _immersive || _commentsOpen || _cleanMode || _feedFullscreen,
    );
  }

  void _scheduleFeedChromeHide() {
    _feedChromeTimer?.cancel();
    if (!_feedFullscreen) return;
    _feedChromeTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_feedFullscreen) return;
      if (MediaQuery.viewInsetsOf(context).bottom > 0) {
        _scheduleFeedChromeHide();
        return;
      }
      setState(() => _feedChromeVisible = false);
    });
  }

  void _toggleFeedChrome() {
    if (!_feedFullscreen) return;
    _feedChromeTimer?.cancel();
    if (_feedChromeVisible) {
      setState(() => _feedChromeVisible = false);
    } else {
      setState(() => _feedChromeVisible = true);
      _scheduleFeedChromeHide();
    }
  }

  Future<void> _toggleFeedFullscreen() async {
    if (_feedFullscreen) {
      await _exitFeedFullscreen();
    } else {
      await _enterFeedFullscreen();
    }
  }

  Future<void> _enterFeedFullscreen() async {
    if (_feedFullscreen) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _feedFullscreen = true;
      _feedChromeVisible = true;
    });
    _notifyImmersive();
    _scheduleFeedChromeHide();
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    try {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } catch (_) {
      // Some HarmonyOS builds may ignore orientation requests.
    }
  }

  Future<void> _exitFeedFullscreen() async {
    if (!_feedFullscreen) return;
    _feedChromeTimer?.cancel();
    if (mounted) {
      setState(() {
        _feedFullscreen = false;
        _feedChromeVisible = true;
      });
    } else {
      _feedFullscreen = false;
      _feedChromeVisible = true;
    }
    _notifyImmersive();
    try {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    } catch (_) {
      // Keep the current orientation if the platform rejects it.
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _handleCommentsOpenChanged(bool open) {
    if (!mounted || _commentsOpen == open) return;
    setState(() => _commentsOpen = open);
    if (open && _feedFullscreen) unawaited(_exitFeedFullscreen());
    _notifyImmersive();
  }

  void _switchSource(FeedSource source) {
    if (source == _source) return;
    final oldController = _pageController;
    _generation++;
    _pageController = PageController();
    _activeIndex.value = 0;
    setState(() {
      _source = source;
      _items.clear();
      _seen.clear();
      _current = 0;
      _biliBatch = 1;
      _douyinBatch = 1;
      _biliBuffer.clear();
      _douyinBuffer.clear();
      _lastBatchError = null;
      _loading = true;
      _loadingMore = false;
      _hasNetworkContent = false;
      _hasMore = true;
      _biliHasMore = true;
      _douyinHasMore = true;
      _error = null;
      _mixFallbackMessage = null;
      _mixFallbackNoticeShown = false;
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => oldController.dispose(),
    );
    _loadMore();
  }

  @override
  void didUpdateWidget(covariant FeedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && _feedFullscreen) {
      unawaited(_exitFeedFullscreen());
    }
    if (widget.active != oldWidget.active) {
      // Keep the current page index while the tab is hidden so its ReelView
      // stays in the preload window; ReelView pauses but keeps the prepared
      // controller. Returning to Home resumes immediately instead of showing
      // a reload spinner.
      _activeIndex.value = _current;
      if (widget.active) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _showMixFallbackIfNeeded(),
        );
        if (_followingChannel &&
            !_followingLoaded &&
            !_followingLoading &&
            mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_loadFollowingChannel());
          });
        }
      }
    }
    if (widget.refreshToken != oldWidget.refreshToken) {
      _refreshFeed();
    }
  }

  void _refreshFeed() {
    PlaybackGate.onNavigation();
    _startupDecodeReady = false;
    _startupDecodePartial = false;
    _startupDecodeTimer?.cancel();
    final oldController = _pageController;
    _generation++;
    _pageController = PageController();
    _activeIndex.value = 0;
    setState(() {
      _items.clear();
      _seen.clear();
      _current = 0;
      _biliBatch = 1;
      _douyinBatch = 1;
      _biliBuffer.clear();
      _douyinBuffer.clear();
      _lastBatchError = null;
      _loading = true;
      _loadingMore = false;
      _hasMore = true;
      _biliHasMore = true;
      _douyinHasMore = true;
      _commentsOpen = false;
      _error = null;
      _mixFallbackMessage = null;
      _mixFallbackNoticeShown = false;
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => oldController.dispose(),
    );
    _loadMore();
  }

  Future<void> _retry() async {
    setState(() {
      _error = null;
      _loading = true;
      _hasMore = true;
    });
    await _loadMore();
  }

  Future<_FeedBatchResult> _fetchFeedBatch(FeedSource source, int batch) async {
    try {
      if (source == FeedSource.douyin) {
        final guest = AppSettings.guestMode.value;
        final cookie = guest
            ? ''
            : (DouyinSession.isLoggedIn ? DouyinSession.cookie : '');
        final mode = AppSettings.douyinOrientation.value;
        final raws = <String>[];
        String? error;
        Future<void> addSource(Future<String> Function() call) async {
          try {
            raws.add(await call());
          } catch (e) {
            error ??= _shortError(e);
          }
        }

        if (mode == 'portrait') {
          // The module feed is the vertical source, but live-room cards come
          // from the tab feed. Merge both and keep only portrait videos plus
          // live cards.
          await addSource(
            () => douyinFeedItemsJson(
              cookie: cookie,
              refreshIndex: batch,
              quality: _qualityQn,
            ),
          );
          await addSource(
            () => douyinModuleFeedItemsJson(
              cookie: cookie,
              refreshIndex: batch,
              quality: _qualityQn,
            ),
          );
        } else if (mode == 'landscape') {
          await addSource(
            () => douyinFeedItemsJson(
              cookie: cookie,
              refreshIndex: batch,
              quality: _qualityQn,
            ),
          );
        } else {
          await addSource(
            () => douyinFeedItemsJson(
              cookie: cookie,
              refreshIndex: batch,
              quality: _qualityQn,
            ),
          );
          await addSource(
            () => douyinModuleFeedItemsJson(
              cookie: cookie,
              refreshIndex: batch,
              quality: _qualityQn,
            ),
          );
        }
        if (raws.isEmpty) {
          return _FeedBatchResult(
            items: const [],
            hasMore: true,
            error: error ?? '抖音推荐流加载失败',
          );
        }
        final items = <ReelEntry>[];
        var hasMore = false;
        for (final raw in raws) {
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          hasMore = hasMore || decoded['has_more'] == true;
          items.addAll(
            (decoded['items'] as List? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(ReelEntry.fromDouyin),
          );
        }
        return _FeedBatchResult(
          items: items
              .where((entry) => _douyinOrientationMatches(entry, mode))
              .toList(),
          hasMore: hasMore,
        );
      }
      final raw = await bilibiliRecommendJson(
        cookie: AppSettings.guestMode.value
            ? ''
            : (BilibiliSession.cookie ?? ''),
        freshIdx: batch,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final data =
          (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
      return _FeedBatchResult(
        items: (data['item'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ReelEntry.fromBilibili)
            .toList(),
        hasMore: true,
      );
    } catch (e) {
      return _FeedBatchResult(
        items: const [],
        hasMore: true,
        error: _shortError(e),
      );
    }
  }

  bool _douyinOrientationMatches(ReelEntry entry, String mode) {
    // A live card has no video width/height; it is not an on-demand video and
    // must remain visible in every orientation mode.
    if (entry.isLive) return true;
    if (mode == 'portrait') return entry.orientation == 'portrait';
    if (mode == 'landscape') return entry.orientation == 'landscape';
    return true;
  }

  List<ReelEntry> _freshEntries(List<ReelEntry> entries) {
    final fresh = <ReelEntry>[];
    for (final entry in entries) {
      if (entry.id.isEmpty) continue;
      if (_seen.add('${entry.platform}:${entry.id}')) fresh.add(entry);
    }
    return fresh;
  }

  Future<bool> _fetchIntoBuffer(FeedSource platform, int generation) async {
    final isDouyin = platform == FeedSource.douyin;
    if (isDouyin ? !_douyinHasMore : !_biliHasMore) return false;
    final batch = isDouyin ? _douyinBatch++ : _biliBatch++;
    if (AppSettings.guestMode.value) {
      debugPrint('[feed] guest mode feed ${platform.name} batch=$batch');
    }
    final result = await _fetchFeedBatch(platform, batch);
    if (generation != _generation) return false;
    if (isDouyin) {
      _douyinHasMore = result.hasMore;
      if (result.error != null) _lastBatchError = result.error;
      final fresh = _freshEntries(result.items);
      _douyinBuffer.addAll(fresh);
      return fresh.isNotEmpty;
    }
    _biliHasMore = result.hasMore;
    if (result.error != null) _lastBatchError = result.error;
    final fresh = _freshEntries(result.items);
    _biliBuffer.addAll(fresh);
    return fresh.isNotEmpty;
  }

  bool _hasMoreForSource(FeedSource source) {
    if (source == FeedSource.mix) {
      return _biliHasMore || _douyinHasMore;
    }
    if (source == FeedSource.douyin) return _douyinHasMore;
    return _biliHasMore;
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final generation = _generation;
    final source = _source;
    _loadingMore = true;
    _lastBatchError = null;
    if (mounted) {
      setState(() {
        if (_items.isEmpty) _loading = true;
        _error = null;
      });
    }
    try {
      final added = <ReelEntry>[];
      if (source == FeedSource.bilibili) {
        if (_biliBuffer.isEmpty) {
          await _fetchIntoBuffer(FeedSource.bilibili, generation);
          if (generation != _generation) return;
        }
        added.addAll(_biliBuffer);
        _biliBuffer.clear();
      } else if (source == FeedSource.douyin) {
        var iterations = 0;
        var noProgress = 0;
        while (added.length < 12 && iterations < 20) {
          iterations++;
          if (_douyinBuffer.isEmpty) {
            if (!_douyinHasMore) break;
            final ok = await _fetchIntoBuffer(FeedSource.douyin, generation);
            if (generation != _generation) return;
            if (!ok) {
              noProgress++;
              if (noProgress >= 3) break;
              continue;
            }
          }
          if (_douyinBuffer.isEmpty) break;
          added.add(_douyinBuffer.removeAt(0));
          noProgress = 0;
        }
      } else {
        var iterations = 0;
        var noProgress = 0;
        String? fallback;
        final ratio = AppSettings.mixBiliRatio.value.clamp(0.0, 1.0);
        var biliCount = _items.where((entry) => !entry.isDouyin).length;
        var douyinCount = _items.length - biliCount;
        while (added.length < 12 && iterations < 24) {
          iterations++;
          if (generation != _generation) return;
          final total = _items.length + added.length + 1;
          final targetBili = (total * ratio).round();
          final wantBili = biliCount < targetBili;
          if (wantBili) {
            if (_biliBuffer.isEmpty && _biliHasMore) {
              final ok = await _fetchIntoBuffer(
                FeedSource.bilibili,
                generation,
              );
              if (generation != _generation) return;
              if (!ok) {
                noProgress++;
                if (noProgress >= 3) break;
              }
            }
            if (_biliBuffer.isNotEmpty) {
              added.add(_biliBuffer.removeAt(0));
              biliCount++;
              noProgress = 0;
              continue;
            }
            if (_douyinBuffer.isEmpty && _douyinHasMore) {
              final ok = await _fetchIntoBuffer(FeedSource.douyin, generation);
              if (generation != _generation) return;
              if (!ok) {
                noProgress++;
                if (noProgress >= 3) break;
              }
            }
            if (_douyinBuffer.isNotEmpty) {
              added.add(_douyinBuffer.removeAt(0));
              douyinCount++;
              fallback ??= 'B站新内容不足，已由抖音补足';
              noProgress = 0;
              continue;
            }
            break;
          }

          if (_douyinBuffer.isEmpty && _douyinHasMore) {
            final ok = await _fetchIntoBuffer(FeedSource.douyin, generation);
            if (generation != _generation) return;
            if (!ok) {
              noProgress++;
              if (noProgress >= 3) break;
            }
          }
          if (_douyinBuffer.isNotEmpty) {
            added.add(_douyinBuffer.removeAt(0));
            douyinCount++;
            noProgress = 0;
            continue;
          }
          if (_biliBuffer.isEmpty && _biliHasMore) {
            final ok = await _fetchIntoBuffer(FeedSource.bilibili, generation);
            if (generation != _generation) return;
            if (!ok) {
              noProgress++;
              if (noProgress >= 3) break;
            }
          }
          if (_biliBuffer.isNotEmpty) {
            added.add(_biliBuffer.removeAt(0));
            biliCount++;
            fallback ??= '抖音内容不足，已由B站补足';
            noProgress = 0;
            continue;
          }
          break;
        }
        if (fallback != null) _mixFallbackMessage = fallback;
      }

      if (!mounted || generation != _generation) return;
      if (added.isNotEmpty) {
        _hasNetworkContent = true;
        setState(() {
          _items.addAll(added);
          _loading = false;
          _error = null;
          _hasMore =
              _hasMoreForSource(source) ||
              _biliBuffer.isNotEmpty ||
              _douyinBuffer.isNotEmpty;
        });
        final bili = _items.where((entry) => !entry.isDouyin).length;
        debugPrint(
          '[feed] source=${source.name} added=${added.length} total=${_items.length} bili=$bili douyin=${_items.length - bili} ratio=${AppSettings.mixBiliRatio.value.toStringAsFixed(2)} buffers=${_biliBuffer.length}/${_douyinBuffer.length}',
        );
        _saveQueue();
        _showMixFallbackIfNeeded();
      } else {
        setState(() {
          _loading = false;
          _hasMore = false;
          if (_items.isEmpty) {
            _error = _lastBatchError ?? '推荐流暂无内容';
          }
        });
      }
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = _shortError(e);
        _loading = false;
      });
    } finally {
      if (generation == _generation) {
        _loadingMore = false;
        if (mounted) setState(() {});
        _notifyPartialBatchError();
        if (mounted && _error == null && _items.length < 6 && _hasMore) {
          scheduleMicrotask(_loadMore);
        }
      }
    }
  }

  Widget _buildNativeVideoPager() {
    final index = _current.clamp(0, _items.length - 1);
    final entry = _items[index];
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _feedDragStartY = event.position.dy;
        _feedDragStartMs = DateTime.now().millisecondsSinceEpoch;
        _feedSwipeTriggered = false;
      },
      onPointerMove: (event) {
        if (_feedSwipeTriggered || _commentsOpen) return;
        final startY = _feedDragStartY;
        if (startY == null) return;
        final dy = event.position.dy - startY;
        if (dy < -110) {
          _feedSwipeTriggered = true;
          unawaited(_advanceToNext());
        } else if (dy > 110) {
          _feedSwipeTriggered = true;
          _showPrevious();
        }
      },
      onPointerUp: (event) {
        final startY = _feedDragStartY;
        _feedDragStartY = null;
        if (startY == null || _commentsOpen || _feedSwipeTriggered) return;
        final dy = event.position.dy - startY;
        final elapsed =
            DateTime.now().millisecondsSinceEpoch - _feedDragStartMs;
        if (elapsed > 900) return;
        if (dy < -110) {
          unawaited(_advanceToNext());
        } else if (dy > 110) {
          _showPrevious();
        }
      },
      onPointerCancel: (_) => _feedDragStartY = null,
      child: ReelView(
        key: ValueKey('${entry.platform}:${entry.id}'),
        entry: entry,
        active: widget.active && !_followingChannel,
        preload: false,
        speedController: _speedController,
        onImmersiveChanged: _handleImmersiveChanged,
        onSearch: widget.onSearch,
        onOpenLogin: widget.onOpenLogin,
        onCommentsOpenChanged: _handleCommentsOpenChanged,
        cleanMode: _cleanMode,
        feedFullscreen: _feedFullscreen,
        feedChromeVisible: _feedChromeVisible,
        onFeedChromeTap: _toggleFeedChrome,
        onFeedFullscreenToggle: _toggleFeedFullscreen,
        onCleanModeChanged: _handleCleanModeChanged,
        onEntryUpdated: _saveQueue,
        commentsCloseSignal: _closeCommentsSignal,
        onAutoNext: _advanceToNext,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_items.isNotEmpty && _current >= 0 && _current < _items.length) {
      final current = _items[_current];
      if (current.isDouyin) {
        CurrentDouyinVideo.update(title: current.title, tags: current.tags);
      } else {
        CurrentDouyinVideo.clear();
      }
    } else {
      CurrentDouyinVideo.clear();
    }
    return PopScope(
      canPop:
          !_commentsOpen &&
          !_followingCommentsOpen &&
          !_cleanMode &&
          !_feedFullscreen &&
          !_followingChannel,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_feedFullscreen) {
          unawaited(_exitFeedFullscreen());
        } else if (_commentsOpen) {
          _closeCommentsSignal.value++;
        } else if (_followingCommentsOpen) {
          _followingCloseCommentsSignal.value++;
        } else if (_cleanMode) {
          _handleCleanModeChanged(false);
        } else if (_followingChannel) {
          _selectRecommendChannel();
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: AppColors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: Offstage(
                offstage: _followingChannel,
                child: _items.isEmpty
                    ? _buildEmptyState()
                    : _nativeVideoPager
                    ? _buildNativeVideoPager()
                    : _FeedHoldFallback(
                        physics: _pagePhysics,
                        controller: _pageController,
                        child: PageView.builder(
                          key: ValueKey(_generation),
                          controller: _pageController,
                          clipBehavior: Clip.none,
                          scrollDirection: Axis.vertical,
                          allowImplicitScrolling: _preloadAhead > 0,
                          physics:
                              _commentsOpen ||
                                  videoRenderPolicy.needsRawPageSwipes
                              ? const NeverScrollableScrollPhysics()
                              : _pagePhysics,
                          // Build N pages on both sides so previous/next ReelViews
                          // can prepare their players before the user swipes.
                          scrollCacheExtent: ScrollCacheExtent.viewport(
                            _preloadAhead.toDouble(),
                          ),
                          itemCount: _items.length,
                          onPageChanged: (index) {
                            final previous = _current;
                            PlaybackGate.onNavigation();
                            _activeIndex.value = index;
                            setState(() => _current = index);
                            _saveQueue();
                            PlaybackTrace.log('feed.page', {
                              'from': previous,
                              'to': index,
                              'entry':
                                  '${_items[index].platform}:${_items[index].id}',
                            });
                            if (index >= _items.length - 6) {
                              _loadMore();
                            }
                          },
                          itemBuilder: (context, index) {
                            final entry = _items[index];
                            return ValueListenableBuilder<int>(
                              valueListenable: _activeIndex,
                              builder: (context, activeIndex, _) {
                                return ReelView(
                                  key: ValueKey(
                                    '${entry.platform}:${entry.id}',
                                  ),
                                  entry: entry,
                                  active:
                                      widget.active &&
                                      activeIndex == index &&
                                      !_followingChannel,
                                  // Decoded window: previous/current/next. Pages
                                  // beyond it only warm their first bytes.
                                  preload:
                                      activeIndex >= 0 &&
                                      index >=
                                          activeIndex -
                                              _feedPreloadBehind(
                                                _decodeAhead,
                                              ) &&
                                      index <= activeIndex + _decodeAhead,
                                  preloadSurface:
                                      _decodeAhead > 0 &&
                                      activeIndex >= 0 &&
                                      index >=
                                          activeIndex -
                                              _feedPreloadBehind(
                                                _decodeAhead,
                                              ) &&
                                      index <= activeIndex + _decodeAhead,
                                  prefetchOnly:
                                      activeIndex >= 0 &&
                                      index > activeIndex + _decodeAhead &&
                                      index <= activeIndex + _preloadAhead,
                                  preloadRank:
                                      activeIndex >= 0 && index > activeIndex
                                      ? index - activeIndex
                                      : 999,
                                  speedController: _speedController,
                                  onImmersiveChanged: _handleImmersiveChanged,
                                  onSearch: widget.onSearch,
                                  onOpenLogin: widget.onOpenLogin,
                                  onOpenLive: widget.onOpenLive,
                                  onCommentsOpenChanged:
                                      _handleCommentsOpenChanged,
                                  cleanMode: _cleanMode,
                                  feedFullscreen: _feedFullscreen,
                                  feedChromeVisible: _feedChromeVisible,
                                  onFeedChromeTap: _toggleFeedChrome,
                                  onFeedFullscreenToggle: _toggleFeedFullscreen,
                                  onCleanModeChanged: _handleCleanModeChanged,
                                  onEntryUpdated: _saveQueue,
                                  commentsCloseSignal: _closeCommentsSignal,
                                  onAutoNext: _advanceToNext,
                                  onSwipeNext:
                                      videoRenderPolicy.needsRawPageSwipes
                                      ? () => unawaited(_advanceToNext())
                                      : null,
                                  onSwipePrevious:
                                      videoRenderPolicy.needsRawPageSwipes
                                      ? _showPrevious
                                      : null,
                                );
                              },
                            );
                          },
                        ),
                      ),
              ),
            ),

            if (_followingEntries.isNotEmpty)
              Positioned.fill(
                child: Offstage(
                  offstage: !_followingChannel,
                  child: _FollowingFeedView(
                    key: ValueKey('following-$_followingVersion'),
                    items: _followingEntries,
                    active: widget.active && _followingChannel,
                    speedController: _speedController,
                    commentsCloseSignal: _followingCloseCommentsSignal,
                    onLoadMore: _loadMoreFollowing,
                    onImmersiveChanged: _handleImmersiveChanged,
                    onCommentsOpenChanged: (open) {
                      if (mounted && _followingCommentsOpen != open) {
                        setState(() => _followingCommentsOpen = open);
                      }
                    },
                    onSearch: widget.onSearch,
                    onOpenLogin: widget.onOpenLogin,
                  ),
                ),
              )
            else if (_followingChannel)
              Positioned.fill(child: _buildFollowingState(theme)),

            if ((widget.onMenu != null || widget.onOpenReading != null) &&
                !_commentsOpen &&
                !_followingCommentsOpen &&
                !_cleanMode &&
                !_feedFullscreen &&
                !_immersive)
              Positioned(
                top: 8,
                left: 12,
                child: SafeArea(
                  child: _FeedChannelBar(
                    onMenu: widget.onMenu,
                    onRecommend: _selectRecommendChannel,
                    onOpenFollowing: _selectFollowingChannel,
                    followingSelected: _followingChannel,
                    mutualOnly: _followingMutualOnly,
                    onToggleMutualOnly: _toggleFollowingMutualOnly,
                    onOpenReading: widget.onOpenReading,
                  ),
                ),
              ),
            if (_cleanMode && _cleanHintVisible)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: SafeArea(
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.black54,
                          borderRadius: BorderRadius.circular(AppRadius.chip),
                        ),
                        child: const Text(
                          '轻点屏幕或双指收拢退出清屏',
                          style: TextStyle(
                            color: AppColors.white,
                            fontSize: AppTextSize.label,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (!_immersive && _loadingMore && _items.isNotEmpty)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.only(bottom: 4),
                  child: const LinearProgressIndicator(minHeight: 2),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<_FollowingPage> _fetchBilibiliFollowingPage({
    required String offset,
    required bool mutualOnly,
  }) async {
    final cookie = BilibiliSession.cookie ?? '';
    if (cookie.isEmpty) {
      return const _FollowingPage(items: [], hasMore: false, next: '');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final suffix = offset.isEmpty
          ? ''
          : '&offset=${Uri.encodeQueryComponent(offset)}';
      final request = await client.getUrl(
        Uri.parse(
          'https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all'
          '?type=video&timezone_offset=-480&features=itemOpusStyle$suffix',
        ),
      );
      request.headers.set(HttpHeaders.userAgentHeader, _bilibiliVideoUA);
      request.headers.set(HttpHeaders.cookieHeader, cookie);
      request.headers.set(HttpHeaders.refererHeader, 'https://t.bilibili.com/');
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/json,text/plain,*/*',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final body = await utf8.decoder.bind(response).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map || decoded['code'] != 0) {
        throw StateError(
          decoded is Map
              ? '${decoded['message'] ?? decoded['code']}'
              : '返回格式异常',
        );
      }
      final data = decoded['data'];
      final items = data is Map ? data['items'] : null;
      if (items is! List) throw StateError('关注流返回格式异常');
      final result = <ReelEntry>[];
      for (final raw in items) {
        if (raw is! Map) continue;
        final modules = raw['modules'];
        if (modules is! Map) continue;
        final dynamicModule = modules['module_dynamic'];
        final major = dynamicModule is Map ? dynamicModule['major'] : null;
        final archive = major is Map ? major['archive'] : null;
        if (archive is! Map) continue;
        final bvid = _text(archive['bvid']);
        if (bvid.isEmpty) continue;
        final author = modules['module_author'];
        final authorMap = author is Map ? author : const <String, dynamic>{};
        final stat = archive['stat'];
        final statMap = stat is Map ? stat : const <String, dynamic>{};
        final title = _text(archive['title']);
        final mid = _text(authorMap['mid']);
        result.add(
          ReelEntry(
            platform: 'bilibili',
            id: bvid,
            aid: _asInt(archive['aid']),
            cid: _asInt(archive['cid']),
            title: title,
            authorName: _text(authorMap['name']),
            authorAvatar: _normalizeUrl(_text(authorMap['face'])),
            authorId: mid,
            authorFollowed: true,
            cover: _normalizeUrl(_text(archive['cover'])),
            directVideoUrl: null,
            likeCount: _asInt(statMap['like']),
            commentCount: _asInt(statMap['reply']),
            shareCount: _asInt(statMap['share']),
            liked: false,
            likeStateKnown: false,
            tags: _hashtagsFromText(title),
            category: '',
            contentType: 'video',
            description: _text(archive['desc']),
            durationMs:
                _durationFromText(_text(archive['duration_text'])) * 1000,
            publishedAt: _asInt(authorMap['pub_ts']),
          ),
        );
      }
      if (mutualOnly && result.isNotEmpty) {
        final mids = result.map((entry) => entry.authorId).toSet();
        final mutual = await _fetchBilibiliMutualMids(mids);
        for (final entry in result) {
          entry.mutualFollow = mutual.contains(entry.authorId);
        }
        result.removeWhere((entry) => !entry.mutualFollow);
      }
      final hasMore = data is Map && data['has_more'] == true;
      final next = data is Map ? _text(data['offset']) : '';
      return _FollowingPage(
        items: result,
        hasMore: hasMore && next.isNotEmpty,
        next: next,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Set<String>> _fetchBilibiliMutualMids(Set<String> mids) async {
    final missing = mids
        .where(
          (mid) => mid.isNotEmpty && !_followingMutualCache.containsKey(mid),
        )
        .toList();
    if (missing.isNotEmpty) {
      final cookie = BilibiliSession.cookie ?? '';
      if (cookie.isEmpty) return const <String>{};
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6);
      try {
        final request = await client.getUrl(
          Uri.parse(
            'https://api.bilibili.com/x/relation/relations'
            '?fids=${Uri.encodeQueryComponent(missing.join(','))}',
          ),
        );
        request.headers.set(HttpHeaders.userAgentHeader, _bilibiliVideoUA);
        request.headers.set(HttpHeaders.cookieHeader, cookie);
        request.headers.set(
          HttpHeaders.refererHeader,
          'https://www.bilibili.com/',
        );
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/json,text/plain,*/*',
        );
        final response = await request.close().timeout(
          const Duration(seconds: 8),
        );
        if (response.statusCode != 200) {
          throw HttpException('HTTP ${response.statusCode}');
        }
        final decoded = jsonDecode(await utf8.decoder.bind(response).join());
        if (decoded is! Map || decoded['code'] != 0) {
          throw StateError(
            decoded is Map
                ? '${decoded['message'] ?? decoded['code']}'
                : '互关关系返回格式异常',
          );
        }
        final data = decoded['data'];
        if (data is! Map) throw StateError('互关关系返回格式异常');
        for (final mid in missing) {
          final relation = data[mid];
          _followingMutualCache[mid] =
              relation is Map && _asInt(relation['attribute']) == 6;
        }
      } finally {
        client.close(force: true);
      }
    }
    return mids.where((mid) => _followingMutualCache[mid] == true).toSet();
  }

  Future<_FollowingPage> _fetchDouyinFollowingPage({
    required String cursor,
    required bool mutualOnly,
  }) async {
    final cookie = DouyinSession.cookie;
    if (!DouyinSession.isLoggedIn || cookie == null || cookie.isEmpty) {
      return const _FollowingPage(items: [], hasMore: false, next: '');
    }
    final raw = await douyinFollowingFeedItemsJson(
      cookie: cookie,
      cursor: cursor,
      quality: _qualityQn,
    );
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final result = <ReelEntry>[];
    final items = decoded['items'];
    if (items is List) {
      for (final rawItem in items) {
        if (rawItem is! Map) continue;
        final item = rawItem.cast<String, dynamic>();
        final entry = ReelEntry.fromDouyin(item);
        if (entry.id.isEmpty) continue;
        if (mutualOnly && !entry.mutualFollow) continue;
        if (!_douyinOrientationMatches(
          entry,
          AppSettings.douyinOrientation.value,
        )) {
          continue;
        }
        result.add(entry);
      }
    }
    return _FollowingPage(
      items: result,
      hasMore: decoded['has_more'] == true && _text(decoded['next']).isNotEmpty,
      next: _text(decoded['next']),
    );
  }

  Future<_FollowingBatch> _fetchFollowingBatch() async {
    final merged = <ReelEntry>[];
    String? errors;
    if (BilibiliSession.isLoggedIn && _followingHasMoreBili) {
      try {
        final page = await _fetchBilibiliFollowingPage(
          offset: _followingBiliOffset,
          mutualOnly: _followingMutualOnly,
        );
        _followingBiliOffset = page.next;
        _followingHasMoreBili = page.hasMore;
        merged.addAll(page.items);
      } catch (e) {
        _followingHasMoreBili = false;
        errors = _shortError(e);
      }
    }
    if (DouyinSession.isLoggedIn && _followingHasMoreDouyin) {
      try {
        final page = await _fetchDouyinFollowingPage(
          cursor: _followingDouyinCursor,
          mutualOnly: _followingMutualOnly,
        );
        _followingDouyinCursor = page.next;
        _followingHasMoreDouyin = page.hasMore;
        merged.addAll(page.items);
      } catch (e) {
        _followingHasMoreDouyin = false;
        errors ??= _shortError(e);
      }
    }
    final fresh = <ReelEntry>[];
    for (final entry in merged) {
      if (_followingSeen.add('${entry.platform}:${entry.id}')) {
        fresh.add(entry);
      }
    }
    // Keep both platforms visible in the merged feed. Sorting strictly by
    // time lets one very active platform bury the other (Douyin's follow feed
    // can return six older cards while Bilibili returns nineteen fresher ones).
    // Preserve each platform's own recency order, then alternate platforms.
    final bili = fresh.where((entry) => !entry.isDouyin).toList()
      ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    final douyin = fresh.where((entry) => entry.isDouyin).toList()
      ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    final out = <ReelEntry>[];
    var biliIndex = 0;
    var douyinIndex = 0;
    final biliFirst =
        bili.isNotEmpty &&
        (douyin.isEmpty || bili.first.publishedAt >= douyin.first.publishedAt);
    while (biliIndex < bili.length || douyinIndex < douyin.length) {
      if (biliFirst) {
        if (biliIndex < bili.length) out.add(bili[biliIndex++]);
        if (douyinIndex < douyin.length) out.add(douyin[douyinIndex++]);
      } else {
        if (douyinIndex < douyin.length) out.add(douyin[douyinIndex++]);
        if (biliIndex < bili.length) out.add(bili[biliIndex++]);
      }
    }
    return _FollowingBatch(items: out, error: errors);
  }

  int _durationFromText(String value) {
    final parts = value.split(':').map(int.tryParse).toList();
    if (parts.isEmpty || parts.any((part) => part == null)) return 0;
    var seconds = 0;
    for (final part in parts) {
      seconds = seconds * 60 + part!;
    }
    return seconds;
  }

  void _selectRecommendChannel() {
    if (!_followingChannel) return;
    setState(() => _followingChannel = false);
    AppSettings.setHomeFollowing(false);
  }

  void _selectFollowingChannel() {
    if (_followingChannel) {
      // Tapping the active tab refreshes the follow feed in place.
      unawaited(_loadFollowingChannel(refresh: true));
      return;
    }
    setState(() => _followingChannel = true);
    AppSettings.setHomeFollowing(true);
    if (!_followingLoaded && !_followingLoading) {
      unawaited(_loadFollowingChannel());
    }
  }

  Future<void> _loadFollowingChannel({bool refresh = false}) async {
    if (_followingLoading) return;
    final generation = ++_followingGeneration;
    final mutualOnly = _followingMutualOnly;
    _followingSeen.clear();
    _followingMutualCache.clear();
    _followingBiliOffset = '';
    _followingDouyinCursor = '0';
    _followingHasMoreBili = BilibiliSession.isLoggedIn;
    _followingHasMoreDouyin = DouyinSession.isLoggedIn;
    if (mounted) {
      setState(() {
        _followingLoading = true;
        _followingLoadingMore = false;
        if (!refresh) _followingError = null;
      });
    }
    String? fetchError;
    final followed = <ReelEntry>[];
    // The two platform follow feeds are merged page by page. Two Bilibili
    // pages contain many more cards than Douyin's follow feed, so fetch a
    // couple of pages per platform up front instead of letting the first
    // screen end after one small page.
    final maxAttempts = mutualOnly ? 5 : 2;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final batch = await _fetchFollowingBatch();
      if (!mounted || generation != _followingGeneration) return;
      followed.addAll(batch.items);
      if (batch.error != null) {
        fetchError = batch.error;
        break;
      }
      final hasMore = _followingHasMoreBili || _followingHasMoreDouyin;
      if (!hasMore) break;
      if (mutualOnly) {
        if (followed.isNotEmpty) break;
      }
    }
    if (!mounted || generation != _followingGeneration) return;
    final noLogin = !BilibiliSession.isLoggedIn && !DouyinSession.isLoggedIn;
    if (followed.isEmpty) {
      final message = fetchError != null
          ? '关注流加载失败：$fetchError'
          : mutualOnly
          ? '互相关注的账号暂时没有新视频'
          : noLogin
          ? '登录抖音或 B站后可查看关注流'
          : '关注流暂时没有新内容';
      setState(() {
        _followingLoading = false;
        _followingLoadingMore = false;
        _followingLoaded = true;
        _followingEntries = const [];
        _followingError = message;
        _followingVersion++;
      });
      return;
    }
    setState(() {
      _followingLoading = false;
      _followingLoadingMore = false;
      _followingLoaded = true;
      _followingEntries = followed;
      _followingError = null;
      _followingVersion++;
    });
  }

  Future<void> _loadMoreFollowing() async {
    if (_followingLoading || _followingLoadingMore) return;
    if (!_followingHasMoreBili && !_followingHasMoreDouyin) return;
    final generation = _followingGeneration;
    if (mounted) {
      setState(() => _followingLoadingMore = true);
    }
    final added = <ReelEntry>[];
    String? fetchError;
    final maxAttempts = _followingMutualOnly ? 4 : 1;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final batch = await _fetchFollowingBatch();
      if (!mounted || generation != _followingGeneration) return;
      added.addAll(batch.items);
      if (batch.error != null) {
        fetchError = batch.error;
        break;
      }
      final hasMore = _followingHasMoreBili || _followingHasMoreDouyin;
      if (!hasMore) break;
      if (!_followingMutualOnly) break;
      if (added.isNotEmpty) break;
    }
    if (!mounted || generation != _followingGeneration) return;
    setState(() {
      _followingLoadingMore = false;
      if (added.isNotEmpty) {
        _followingEntries = [..._followingEntries, ...added];
        _followingError = null;
      }
    });
    if (fetchError != null && added.isEmpty && _followingEntries.isNotEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('关注流加载更多失败：$fetchError')));
    }
  }

  void _toggleFollowingMutualOnly() {
    final next = !_followingMutualOnly;
    setState(() => _followingMutualOnly = next);
    AppSettings.setFollowingMutualOnly(next);
    unawaited(_loadFollowingChannel(refresh: true));
  }

  Widget _buildFollowingState(ThemeData theme) {
    if (_followingLoading && _followingEntries.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('正在加载关注视频…', style: TextStyle(color: AppColors.white70)),
          ],
        ),
      );
    }
    if (_followingError != null && _followingEntries.isEmpty) {
      final needLogin =
          !BilibiliSession.isLoggedIn && !DouyinSession.isLoggedIn;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.people_alt_outlined,
                size: 46,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(
                _followingError!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: _followingLoading
                        ? null
                        : () => _loadFollowingChannel(refresh: true),
                    child: const Text('刷新'),
                  ),
                  if (_followingMutualOnly)
                    OutlinedButton(
                      onPressed: _toggleFollowingMutualOnly,
                      child: const Text('关闭仅互关'),
                    ),
                  if (needLogin && widget.onOpenLogin != null)
                    FilledButton(
                      onPressed: widget.onOpenLogin,
                      child: const Text('去登录'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildEmptyState() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.white),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _error ?? '推荐流暂无内容',
            style: const TextStyle(color: AppColors.white),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _retry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class ReelView extends StatefulWidget {
  const ReelView({
    super.key,
    required this.entry,
    required this.active,
    required this.speedController,
    this.preload = false,
    this.preloadSurface = false,
    this.prefetchOnly = false,
    this.preloadRank = 999,
    this.onImmersiveChanged,
    this.onSearch,
    this.onOpenLogin,
    this.onOpenLive,
    this.onCommentsOpenChanged,
    this.cleanMode = false,
    this.feedFullscreen = false,
    this.feedChromeVisible = true,
    this.onFeedChromeTap,
    this.onFeedFullscreenToggle,
    this.onCleanModeChanged,
    this.commentsCloseSignal,
    this.onAutoNext,
    this.onSwipeNext,
    this.onSwipePrevious,
    this.onEntryUpdated,
  });

  final ReelEntry entry;
  final bool active;
  final bool preload;

  /// Resolve the media URL and warm only its initial bytes. No AVPlayer or
  /// surface is created; used for pages beyond the decoded neighbour window.
  final bool prefetchOnly;

  /// 1 = immediate next page, 2 = second next, >=3 = byte-only prefetch.
  final int preloadRank;

  /// Build the XComponent surface for the immediate neighbours before the
  /// swipe. A prepared surface turns the page transition into an instant
  /// frame swap instead of waiting for AVPlayer to prepare after activation.
  final bool preloadSurface;
  final PlaybackSpeedController speedController;
  final ValueChanged<bool>? onImmersiveChanged;
  final Future<void> Function()? onSearch;
  final VoidCallback? onOpenLogin;
  final ValueChanged<Map<String, dynamic>>? onOpenLive;
  final ValueChanged<bool>? onCommentsOpenChanged;
  final bool cleanMode;
  final bool feedFullscreen;
  final bool feedChromeVisible;
  final VoidCallback? onFeedChromeTap;
  final VoidCallback? onFeedFullscreenToggle;
  final ValueChanged<bool>? onCleanModeChanged;
  final ValueNotifier<int>? commentsCloseSignal;
  final VoidCallback? onAutoNext;
  final VoidCallback? onSwipeNext;
  final VoidCallback? onSwipePrevious;
  final VoidCallback? onEntryUpdated;

  @override
  State<ReelView> createState() => _ReelViewState();
}

bool _hasMeaningfulCaption(String text, String title) {
  final value = text.trim();
  if (value.isEmpty || value == title.trim()) return false;
  return RegExp(r'[A-Za-z0-9\u4e00-\u9fff]').hasMatch(value);
}

class _ReelViewState extends State<ReelView>
    with WidgetsBindingObserver, RouteAware {
  VideoPlayerController? _controller;
  bool _loading = false;
  bool _likeBusy = false;
  bool _likeStateLoading = false;
  int _likeMutationSeq = 0;
  int _likeBurstSerial = 0;
  Offset? _doubleTapPosition;
  bool _followBusy = false;
  bool _longPressing = false;
  bool _centerLongPressing = false;
  bool _settingsOpen = false;
  double? _rawSwipeStartY;
  int? _rawSwipePointer;
  int _rawSwipeStartMs = 0;
  bool _rawSwipeTriggered = false;
  bool _autoplayHandled = false;
  Offset? _primaryDownPosition;
  bool _commentsOpen = false;
  bool _commentsExpanded = false;
  bool _commentsSheetMounted = false;
  Timer? _commentPrefetchTimer;
  bool _titleExpanded = false;
  bool _startedLocked = false;
  bool _cleanGestureHandled = false;
  final Map<int, Offset> _pointers = {};
  double? _pinchStartDistance;
  _LongPressSpeedAction? _longPressAction;
  double _preLongSpeed = 1.0;
  Future<void>? _likeStateTask;
  Timer? _preloadTimer;
  StreamSubscription<int>? _firstFrameSubscription;
  String? _error;
  final Stopwatch _dwellWatch = Stopwatch();
  bool _dwellRunning = false;
  bool _appActive = true;
  bool _backgroundPaused = false;
  bool _routeActive = true;
  bool _routePaused = false;
  PageRoute<dynamic>? _reelRoute;
  bool _pageRouteCovered = false;
  bool _pageRoutePaused = false;
  bool _tagsFetched = false;
  bool _douyinUrlStale = false;
  bool _qualityReloading = false;
  bool _qualityReloadPending = false;
  int _resumePositionMs = 0;
  bool _resumePaused = false;
  bool _qualityPromptShown = false;
  String? _cachePinnedKey;
  String? _cacheSeenKey;
  String? _loadedCacheKey;
  bool _usingLocalCache = false;
  bool _disableLocalCache = false;
  bool _frameReady = false;
  bool _prefetchIssued = false;
  bool _poolOwnsController = false;
  int _activeInitRetries = 0;
  bool _refreshColdStartDouyinUrl = false;
  bool _refreshColdStartBiliUrl = false;
  bool _recoveringError = false;
  bool _preplayMuted = false;
  Timer? _preplayTimer;
  Timer? _activeReseekTimer;
  Timer? _fastRestartTimer;
  int _fastRestartCount = 0;
  int _errorRecoveryAttempts = 0;
  Timer? _frameWatchdog;
  int _preloadGateToken = 0;
  String _traceValueSignature = '';

  @override
  void initState() {
    super.initState();
    if (widget.entry.isLive) return;
    PlaybackTrace.log('reel.init', _traceData());
    _firstFrameSubscription = VideoPlayerOhosFirstFrame.stream.listen(
      _onFirstFrame,
    );
    if (widget.active) {
      _activeReelStates.add(this);
      // Cached feed queues can be up to two hours old. Douyin CDN URLs are
      // short-lived, so refresh the active cold-start item before touching its
      // byte cache; otherwise the local proxy fails on an expired upstream URL
      // and the first frame waits for a second retry.
      if (widget.entry.isDouyin) {
        _refreshColdStartDouyinUrl =
            (widget.entry.directVideoUrl ?? '').isEmpty;
      } else if (widget.entry.platform == 'bilibili') {
        // Bilibili CDN URLs also expire. On the active cold-start page use a
        // fresh play URL instead of spending the startup budget timing out on
        // a stale cached URL and only then fetching the fresh one.
        // Signed play URLs are valid for a couple of hours. Reuse a recently
        // resolved URL so a restart does not pay view/playurl/CDN selection
        // again; stale URLs fall back to a fresh resolve and recovery forces a
        // refresh on 403.
        final resolvedAt = widget.entry.directVideoUrlAt;
        final ageMs = resolvedAt > 0
            ? DateTime.now().millisecondsSinceEpoch - resolvedAt
            : -1;
        final freshDirect =
            (widget.entry.directVideoUrl ?? '').isNotEmpty &&
            ageMs >= 0 &&
            ageMs < 30 * 60 * 1000;
        _refreshColdStartBiliUrl = !freshDirect;
      }
    }
    WidgetsBinding.instance.addObserver(this);
    appPageRouteTracker.top.addListener(_handleTopPageRouteChanged);
    widget.commentsCloseSignal?.addListener(_handleCommentsCloseSignal);
    widget.speedController.speed.addListener(_onSpeedChanged);
    widget.speedController.locked.addListener(_onLockChanged);
    AppSettings.autoplayNext.addListener(_onAutoplayChanged);
    AppSettings.quality.addListener(_onQualitySettingChanged);
    if (widget.active) {
      _startDwell();
      _scheduleCommentPrefetch();
      unawaited(_activate());
    } else if (widget.preload) {
      _schedulePreload();
    } else if (widget.prefetchOnly) {
      _schedulePrefetchOnly();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.entry.isLive) return;
    final route = ModalRoute.of(context);
    final pageRoute = route is PageRoute<dynamic> ? route : null;
    if (identical(pageRoute, _reelRoute)) return;
    if (_reelRoute != null) pageRouteObserver.unsubscribe(this);
    _reelRoute = pageRoute;
    _routeActive = pageRoute?.isCurrent ?? true;
    if (pageRoute != null) pageRouteObserver.subscribe(this, pageRoute);
    _handleTopPageRouteChanged();
    if (_routeActive) {
      _scheduleCommentPrefetch();
    } else {
      _cancelCommentPrefetch();
    }
  }

  @override
  void didPushNext() {
    _routeActive = false;
    _cancelCommentPrefetch();
    _stopDwell();
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      if (controller.value.isPlaying) _routePaused = true;
      unawaited(controller.pause());
    }
  }

  /// The root navigator may push a page while a modal (for example the quick
  /// panel) is on top; [pageRouteObserver] then cannot see the feed page.
  /// Track full-screen page routes globally so the feed always pauses.
  void _handleTopPageRouteChanged() {
    if (!mounted) return;
    final route = _reelRoute;
    final top = appPageRouteTracker.top.value;
    final covered = route != null && top != null && !identical(route, top);
    if (covered) {
      _pageRouteCovered = true;
      _cancelCommentPrefetch();
      _stopDwell();
      final controller = _controller;
      if (widget.active) {
        if (controller == null || !controller.value.isInitialized) {
          _pageRoutePaused = true;
        } else {
          if (controller.value.isPlaying) _pageRoutePaused = true;
          unawaited(controller.pause());
        }
      }
    } else if (_pageRouteCovered) {
      _pageRouteCovered = false;
      _resumeIfVisible();
      _scheduleCommentPrefetch();
    }
  }

  @override
  void didPopNext() {
    _routeActive = true;
    _resumeIfVisible();
    _scheduleCommentPrefetch();
  }

  void _resumeIfVisible() {
    if (!mounted ||
        !widget.active ||
        !_appActive ||
        !_routeActive ||
        _pageRouteCovered) {
      return;
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (_backgroundPaused || _routePaused || _pageRoutePaused) {
      _backgroundPaused = false;
      _routePaused = false;
      _pageRoutePaused = false;
      _trace('reel.resume_visible');
      unawaited(controller.play());
      _startDwell();
    }
  }

  void _schedulePrefetchOnly() {
    if (!_appActive || _controller != null || _loading || _prefetchIssued) {
      return;
    }
    final entry = widget.entry;
    if (entry.cover.isNotEmpty) {
      unawaited(
        precacheImage(
          NetworkImage(entry.cover, headers: _imageHeaders(entry.platform)),
          context,
        ),
      );
    }
    _prefetchIssued = true;
    debugPrint(
      '[prefetch] schedule ${widget.entry.platform}:${widget.entry.id}',
    );
    _preloadTimer ??= Timer(const Duration(milliseconds: 220), () {
      _preloadTimer = null;
      unawaited(() async {
        final token = PlaybackGate.generation;
        if (!await PlaybackGate.waitForAllowed(token)) return;
        if (token != PlaybackGate.generation) return;
        if (!mounted || !widget.prefetchOnly || widget.active) return;
        await _loadVideo();
      }());
    });
  }

  void _schedulePreload() {
    if (!_appActive || _controller != null || _loading) return;
    final entry = widget.entry;
    if (entry.cover.isNotEmpty) {
      unawaited(
        precacheImage(
          NetworkImage(entry.cover, headers: _imageHeaders(entry.platform)),
          context,
        ),
      );
    }
    debugPrint(
      '[preload] schedule ${widget.entry.platform}:${widget.entry.id}',
    );
    if (_preloadGateToken != 0) return;
    final token = ++_preloadGateToken;
    _preloadTimer ??= Timer(const Duration(milliseconds: 180), () {
      _preloadTimer = null;
      unawaited(() async {
        // Douyin-style priority: preload only after the active player has a
        // healthy buffer. A swipe invalidates this generation and cancels the
        // queued low-priority work.
        final generation = PlaybackGate.generation;
        if (!await PlaybackGate.waitForAllowed(generation)) return;
        if (generation != PlaybackGate.generation) return;
        if (!mounted || token != _preloadGateToken) return;
        _preloadGateToken = 0;
        if (widget.active || !widget.preload) return;
        await _loadVideo();
      }());
    });
  }

  void _cancelPreload() {
    _preloadGateToken++;
    _preloadTimer?.cancel();
    _preloadTimer = null;
  }

  void _scheduleCommentPrefetch() {
    _commentPrefetchTimer?.cancel();
    _commentPrefetchTimer = null;
    if (!mounted ||
        !widget.active ||
        _commentsOpen ||
        !_appActive ||
        !_routeActive) {
      return;
    }
    final entry = widget.entry;
    if (entry.platform == 'bilibili' && entry.aid <= 0) return;
    if (CommentPrefetch.instance.hasFresh(
      platform: entry.platform,
      id: entry.id,
    )) {
      return;
    }
    _commentPrefetchTimer = Timer(const Duration(milliseconds: 300), () {
      _commentPrefetchTimer = null;
      unawaited(() async {
        // Comments are secondary; wait for a healthy active buffer too.
        final generation = PlaybackGate.generation;
        if (!await PlaybackGate.waitForAllowed(generation)) return;
        if (generation != PlaybackGate.generation) return;
        if (!mounted ||
            !widget.active ||
            _commentsOpen ||
            !_appActive ||
            !_routeActive) {
          return;
        }
        if (entry.platform == 'bilibili' && entry.aid <= 0) return;
        try {
          await CommentPrefetch.instance.ensure(
            platform: entry.platform,
            id: entry.id,
            aid: entry.aid,
          );
        } catch (_) {
          // The sheet retries through the same service when opened.
        }
      }());
    });
  }

  void _cancelCommentPrefetch() {
    _commentPrefetchTimer?.cancel();
    _commentPrefetchTimer = null;
  }

  void _onSpeedChanged() {
    final controller = _controller;
    if (controller != null && !_longPressing) {
      unawaited(
        controller.setPlaybackSpeed(widget.speedController.speed.value),
      );
    }
    if (mounted) setState(() {});
  }

  void _onLockChanged() {
    if (mounted) setState(() {});
  }

  void _onAutoplayChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    _autoplayHandled = false;
    unawaited(controller.setLooping(!AppSettings.autoplayNext.value));
  }

  void _onQualitySettingChanged() {
    if (!mounted) return;
    if (widget.entry.isDouyin) _douyinUrlStale = true;
    if (widget.active) {
      unawaited(_reloadCurrentForQuality());
    } else if (widget.preload && _controller != null) {
      final controller = _controller;
      _controller = null;
      if (controller != null) unawaited(_retireController(controller));
      if (mounted) setState(() {});
    }
  }

  Future<bool> _refreshDouyinUrlForQuality() async {
    if (!widget.entry.isDouyin) return true;
    try {
      final raw = await douyinVideoDetailJson(
        cookie: DouyinSession.cookie,
        awemeId: widget.entry.id,
        quality: AppSettings.qualityQn,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final item = (decoded['item'] as Map?)?.cast<String, dynamic>() ?? {};
      final url = _text(item['video_url']);
      if (url.isEmpty) return false;
      widget.entry.directVideoUrl = url;
      widget.entry.selectedQualityGear = _text(item['selected_quality']);
      final duration = _asInt(item['duration_ms']);
      if (duration > 0) widget.entry.durationMs = duration;
      _douyinUrlStale = false;
      widget.onEntryUpdated?.call();
      return true;
    } catch (e) {
      debugPrint('[quality] douyin detail failed: $e');
      return false;
    }
  }

  Future<void> _reloadCurrentForQuality() async {
    if (_qualityReloading) return;
    if (_loading) {
      _qualityReloadPending = true;
      return;
    }
    _qualityReloading = true;
    debugPrint(
      '[quality] reload ${widget.entry.platform}:${widget.entry.id} qn=${AppSettings.qualityQn}',
    );
    try {
      if (widget.entry.isDouyin && !await _refreshDouyinUrlForQuality()) {
        _showMessage('切换清晰度失败，请稍后重试');
        return;
      }
      final old = _controller;
      final position = old?.value.position ?? Duration.zero;
      final wasPlaying = old?.value.isPlaying ?? true;
      _stopDwell();
      _controller = null;
      _resumePositionMs = position.inMilliseconds;
      _resumePaused = !wasPlaying;
      if (old != null) await _retireController(old);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = null;
      });
      await _loadVideo();
    } finally {
      _qualityReloading = false;
    }
  }

  void _maybeShowQualityFallback() {
    if (!mounted || !widget.active || _qualityPromptShown) return;
    if (AppSettings.quality.value == 'auto') {
      _qualityPromptShown = true;
      return;
    }
    var actual = 0;
    if (widget.entry.isDouyin) {
      final gear = widget.entry.selectedQualityGear.toLowerCase();
      if (gear.contains('1080')) {
        actual = 80;
      } else if (gear.contains('720')) {
        actual = 64;
      } else if (gear.contains('540') || gear.contains('480')) {
        actual = 32;
      }
    } else {
      actual = widget.entry.selectedQualityQn;
    }
    if (actual <= 0) return;
    _qualityPromptShown = true;
    if (actual < AppSettings.qualityQn) {
      _showMessage('平台不支持所选清晰度，已自动降级');
    }
  }

  Map<String, Object?> _traceData([Map<String, Object?> extra = const {}]) {
    final controller = _controller;
    final value = controller?.value;
    return <String, Object?>{
      'reel': '${widget.entry.platform}:${widget.entry.id}',
      'active': widget.active,
      'preload': widget.preload,
      'prefetch': widget.prefetchOnly,
      'pid': controller?.playerId,
      if (value != null) 'init': value.isInitialized,
      if (value != null) 'playing': value.isPlaying,
      if (value != null) 'buffering': value.isBuffering,
      if (value != null) 'err': value.hasError,
      if (value != null) 'pos': value.position.inMilliseconds,
      if (value != null) 'dur': value.duration.inMilliseconds,
      ...extra,
    };
  }

  void _trace(String event, [Map<String, Object?> extra = const {}]) {
    PlaybackTrace.log(event, _traceData(extra));
  }

  void _startMutedPreplay() {
    if (_preplayMuted || _frameReady) return;
    if (!widget.preload || widget.active || widget.preloadRank != 1) return;
    if (feedVideoViewType != VideoViewType.textureView) return;
    final controller = _controller;
    if (controller == null) return;
    _preplayMuted = true;
    unawaited(() async {
      try {
        await controller.setVolume(0);
        if (!mounted ||
            !widget.preload ||
            widget.active ||
            widget.preloadRank != 1) {
          if (widget.active) {
            _preplayMuted = false;
            await controller.setVolume(1);
          }
          return;
        }
        await controller.play();
        _preplayTimer?.cancel();
        _preplayTimer = Timer(const Duration(seconds: 2), () {
          if (!mounted || _frameReady) return;
          unawaited(controller.pause().catchError((_) {}));
        });
      } catch (_) {}
    }());
  }

  void _scheduleFastRestart(int delayMs) {
    if (_fastRestartTimer != null || _fastRestartCount >= 1) return;
    _fastRestartTimer = Timer(Duration(milliseconds: delayMs), () async {
      _fastRestartTimer = null;
      if (!mounted || !widget.active || _frameReady || _recoveringError) return;
      final old = _controller;
      if (old == null) return;
      _fastRestartCount += 1;
      _trace('reel.fast_restart');
      _controller = null;
      _activeReseekTimer?.cancel();
      _activeReseekTimer = null;
      await _retireController(old);
      if (!mounted || !widget.active) return;
      setState(() {
        _frameReady = false;
        _loading = false;
        _error = null;
      });
      await _loadVideo();
    });
  }

  void _armFrameWatchdog() {
    if (!widget.active || _frameReady) return;
    _frameWatchdog ??= Timer(const Duration(milliseconds: 5000), () {
      _frameWatchdog = null;
      if (!mounted || !widget.active || _frameReady) return;
      _trace('reel.frame_watchdog');
      unawaited(_recoverBrokenPlayer());
    });
  }

  void _cancelFrameWatchdog() {
    _frameWatchdog?.cancel();
    _frameWatchdog = null;
  }

  void _onFirstFrame(int playerId) {
    final controller = _controller;
    if (controller == null || controller.playerId != playerId) return;
    _trace('reel.first_frame_event', {
      'eventPid': playerId,
      'mounted': mounted,
    });
    if (!mounted) return;
    if (!widget.active) {
      // A texture preload can emit its first frame while it is still
      // offscreen. Keep that state so activating the page shows the decoded
      // texture immediately instead of waiting for a second event.
      if (widget.preload && !_frameReady) {
        _frameReady = true;
        PlaybackReadiness.markReady(widget.entry.platform, widget.entry.id);
        if (_preplayMuted) {
          _preplayTimer?.cancel();
          unawaited(controller.pause().catchError((_) {}));
        }
      }
      return;
    }
    if (_frameReady) return;
    _frameReady = true;
    _activeReseekTimer?.cancel();
    _activeReseekTimer = null;
    _fastRestartTimer?.cancel();
    _fastRestartTimer = null;
    _fastRestartCount = 0;
    _cancelFrameWatchdog();
    _errorRecoveryAttempts = 0;
    PlaybackReadiness.markReady(widget.entry.platform, widget.entry.id);
    StartupPriority.markFirstFrameReady();
    PlaybackGate.markFirstFrame();
    debugPrint(
      '[video] first frame ${widget.entry.platform}:${widget.entry.id}',
    );
    setState(() {});
  }

  void _onVideoValue() {
    final controller = _controller;
    if (!mounted || controller == null) return;
    final value = controller.value;
    if (!widget.active) {
      if (widget.preload &&
          value.isInitialized &&
          value.duration > Duration.zero) {
        PlaybackReadiness.markReady(widget.entry.platform, widget.entry.id);
        PlaybackGate.notePrepared(widget.preloadRank);
      }
      return;
    }
    if (value.hasError && !_usingLocalCache) {
      unawaited(_recoverBrokenPlayer());
      return;
    }
    if (_usingLocalCache &&
        (value.hasError ||
            (value.isInitialized &&
                _localCacheLooksTruncated(value.duration)))) {
      // Platform-view playback can fail while preparing (before initialized),
      // e.g. the local-cache proxy returns 503 for an expired CDN URL. It can
      // also report only the prefetched prefix as duration; retry directly
      // instead of looping that fragment or leaving a black frame.
      debugPrint(
        '[video-cache] local duration ${value.duration.inMilliseconds}ms '
        'vs expected ${widget.entry.durationMs}ms; retry direct',
      );
      _fallbackFromLocalCache();
      return;
    }
    if (!value.isInitialized) return;
    var bufferedEnd = value.position;
    for (final range in value.buffered) {
      if (range.end > bufferedEnd) bufferedEnd = range.end;
    }
    final duration = value.duration;
    PlaybackGate.reportBuffer(
      bufferAhead: bufferedEnd > value.position
          ? bufferedEnd - value.position
          : Duration.zero,
      position: value.position,
      duration: duration,
      fullyBuffered:
          duration > Duration.zero &&
          bufferedEnd >= duration - const Duration(milliseconds: 500),
    );
    if (!_frameReady && value.isPlaying) {
      _armFrameWatchdog();
    }
    if (!_frameReady &&
        (value.isPlaying || value.position > Duration.zero) &&
        Platform.operatingSystem != 'ohos') {
      _frameReady = true;
      _cancelFrameWatchdog();
      PlaybackReadiness.markReady(widget.entry.platform, widget.entry.id);
      StartupPriority.markFirstFrameReady();
      PlaybackGate.markFirstFrame();
      debugPrint(
        '[video] first frame ${widget.entry.platform}:${widget.entry.id}',
      );
      if (mounted) setState(() {});
    }
    if (value.isPlaying) {
      _startDwell();
      final key = _cachePinnedKey;
      if (key != null && _cacheSeenKey != key) {
        _cacheSeenKey = key;
        unawaited(VideoCacheService.instance.markSeen(key));
      }
    } else if (_dwellRunning) {
      _stopDwell();
    }
    // Platform-view video emits initialized/completed events around the
    // XComponent attach. Do not auto-advance until a real duration and play
    // position have been reported; otherwise the feed can churn players every
    // second and never let the surface attach.
    if (value.duration <= Duration.zero || value.position <= Duration.zero) {
      _autoplayHandled = false;
      return;
    }
    final atEnd = value.position >= value.duration;
    if (!value.isCompleted && !atEnd) {
      _autoplayHandled = false;
      return;
    }
    if (_usingLocalCache) {
      final expected = widget.entry.durationMs;
      final position = value.position.inMilliseconds;
      if (expected > 0 && position > 0 && position < expected * 0.6) {
        // The local proxy ended at the prefetched prefix even though the feed
        // knows the item is much longer. Retry direct rather than repeating
        // or auto-advancing on a truncated fragment.
        debugPrint(
          '[video-cache] local ended at ${position}ms of ${expected}ms; '
          'retry direct',
        );
        _fallbackFromLocalCache();
        return;
      }
    }
    if (_autoplayHandled || !AppSettings.autoplayNext.value) return;
    _autoplayHandled = true;
    widget.onAutoNext?.call();
  }

  @override
  void didUpdateWidget(covariant ReelView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _trace('reel.active_change', {'from': oldWidget.active});
      if (widget.active) {
        if (_controller != null) _armFrameWatchdog();
      } else {
        _cancelFrameWatchdog();
        _activeReseekTimer?.cancel();
        _activeReseekTimer = null;
        _fastRestartTimer?.cancel();
        _fastRestartTimer = null;
      }
    }
    if (!widget.entry.isLive) {
      if (widget.active) {
        _activeReelStates.add(this);
      } else {
        _activeReelStates.remove(this);
      }
    }
    if (widget.active && !oldWidget.active) {
      _startDwell();
      _scheduleCommentPrefetch();
    } else if (!widget.active && oldWidget.active) {
      _stopDwell();
      _cancelCommentPrefetch();
    }
    if (!widget.active && widget.preload) {
      if (widget.preloadRank == 1) {
        _startMutedPreplay();
      } else if (_preplayMuted && !_frameReady && widget.preloadRank > 1) {
        _preplayMuted = false;
        _preplayTimer?.cancel();
        final controller = _controller;
        if (controller != null) {
          unawaited(controller.pause().catchError((_) {}));
          unawaited(controller.setVolume(1).catchError((_) {}));
        }
      }
    }
    if (oldWidget.commentsCloseSignal != widget.commentsCloseSignal) {
      oldWidget.commentsCloseSignal?.removeListener(_handleCommentsCloseSignal);
      widget.commentsCloseSignal?.addListener(_handleCommentsCloseSignal);
    }
    if (oldWidget.speedController != widget.speedController) {
      oldWidget.speedController.speed.removeListener(_onSpeedChanged);
      oldWidget.speedController.locked.removeListener(_onLockChanged);
      widget.speedController.speed.addListener(_onSpeedChanged);
      widget.speedController.locked.addListener(_onLockChanged);
      final controller = _controller;
      if (controller != null) {
        unawaited(
          controller.setPlaybackSpeed(widget.speedController.speed.value),
        );
      }
    }
    if (widget.active) {
      _cancelPreload();
      final existing = _controller;
      assert(() {
        debugPrint(
          '[preload] activate ${widget.entry.platform}:${widget.entry.id} preloaded=${_controller != null}',
        );
        return true;
      }());
      if (_frameReady) {
        PlaybackGate.markFirstFrame();
      }
      final existingPrepared = _controller?.value;
      if (widget.preload &&
          existingPrepared != null &&
          existingPrepared.isInitialized &&
          existingPrepared.duration > Duration.zero) {
        PlaybackGate.notePrepared(widget.preloadRank);
      }
      if (_controller == null && !_loading) {
        unawaited(_activate());
      } else if (_controller?.value.hasError == true) {
        unawaited(_recoverBrokenPlayer());
      } else {
        final activeController = _controller;
        if (activeController != null && !_frameReady) {
          // HAP preloaded players are prepared on a temporary texture surface.
          // After switching to the real XComponent, a seek(0) forces the
          // decoder to emit a frame on the new surface before play().
          unawaited(activeController.seekTo(Duration.zero).catchError((_) {}));
          // A small number of prepared texture players stall after the first
          // seek. Retry once shortly after activation; most pages already
          // have a frame by then and the timer is cancelled.
          _activeReseekTimer?.cancel();
          _activeReseekTimer = Timer(const Duration(milliseconds: 350), () {
            _activeReseekTimer = null;
            if (!mounted || !widget.active || _frameReady) return;
            final controller = _controller;
            if (controller == null || controller.value.hasError) return;
            unawaited(controller.seekTo(Duration.zero).catchError((_) {}));
            unawaited(controller.play().catchError((_) {}));
          });
        }
        if (!_frameReady && activeController != null) {
          _scheduleFastRestart(1200);
        }
        if (_appActive && _routeActive && !_pageRouteCovered) {
          _routePaused = false;
          _pageRoutePaused = false;
          if (_preplayMuted) {
            _preplayMuted = false;
            unawaited(activeController?.setVolume(1) ?? Future<void>.value());
          }
          _trace('reel.play_existing');
          unawaited(_controller?.play());
        }
        final cacheKey = _loadedCacheKey;
        if (cacheKey != null) _pinCacheKey(cacheKey);
        _startLikeStateFetch();
        _maybeShowQualityFallback();
      }
    } else {
      _resetCommentsForVideoSwitch();
      final controller = _controller;
      if (controller != null && controller.value.isInitialized) {
        _trace('reel.pause_inactive');
        unawaited(controller.pause());
      }
      _unpinCacheKey();
      if (widget.preload) {
        _schedulePreload();
      } else if (widget.prefetchOnly) {
        if (controller != null) {
          _controller = null;
          _loading = false;
          unawaited(_retireController(controller));
          if (mounted) setState(() {});
        }
        _schedulePrefetchOnly();
      } else {
        _cancelPreload();
        if (controller != null) {
          _controller = null;
          _loading = false;
          unawaited(_retireController(controller));
          if (mounted) setState(() {});
        }
      }
    }
  }

  Future<void> _recoverBrokenPlayer() async {
    if (!mounted ||
        !widget.active ||
        _recoveringError ||
        _errorRecoveryAttempts >= 3) {
      return;
    }
    _recoveringError = true;
    _errorRecoveryAttempts += 1;
    _trace('reel.recover_error', {
      'attempt': _errorRecoveryAttempts,
      'error': _controller?.value.errorDescription,
    });
    // Signed CDN URLs can expire or be rejected with 403. Retrying the same
    // cached URL is a guaranteed loop for a preloaded page, so force a fresh
    // resolve on the recovery attempt.
    if (widget.entry.isDouyin) {
      _douyinUrlStale = true;
    } else if (widget.entry.platform == 'bilibili') {
      _refreshColdStartBiliUrl = true;
    }
    final old = _controller;
    _controller = null;
    if (old != null) await _retireController(old);
    if (!mounted) {
      _recoveringError = false;
      return;
    }
    setState(() {
      _loading = false;
      _error = null;
      _frameReady = false;
    });
    if (widget.active) await _loadVideo();
    _recoveringError = false;
  }

  Future<void> _activate() async {
    if (widget.entry.isLive) return;
    _trace('reel.activate_begin');
    _startLikeStateFetch();
    if (_controller == null && !_loading) {
      await _loadVideo();
    } else if (_controller != null && widget.active) {
      await _controller!.play();
    }
  }

  void _startLikeStateFetch() {
    if (widget.entry.isDouyin || widget.entry.likeStateKnown) return;
    if (_likeStateTask != null) return;
    _likeStateTask = _fetchLikeState();
    _likeStateTask!.whenComplete(() => _likeStateTask = null);
  }

  Future<void> _fetchLikeState() async {
    if (widget.entry.likeStateKnown || widget.entry.isDouyin) return;
    final cookie = BilibiliSession.cookie;
    if (cookie == null || cookie.isEmpty) {
      widget.entry.likeStateKnown = true;
      return;
    }
    if (_likeStateLoading) return;
    _likeStateLoading = true;
    final sequence = _likeMutationSeq;
    try {
      final raw = await bilibiliHasLikeJson(
        cookie: cookie,
        bvid: widget.entry.id,
      );
      if (sequence != _likeMutationSeq) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      widget.entry.liked = _asInt(decoded['data']) == 1;
      widget.entry.likeStateKnown = true;
      if (mounted) setState(() {});
    } catch (_) {
      // Unknown state is fine; the next tap can still reconcile it.
    } finally {
      _likeStateLoading = false;
    }
  }

  void _applyBiliMetadata(Map<String, dynamic> decoded) {
    final rawTags = decoded['tags'];
    if (rawTags is List) {
      final tags = rawTags
          .whereType<Object>()
          .map((value) => value.toString().trim())
          .where((value) => value.isNotEmpty)
          .toList();
      if (tags.isNotEmpty) widget.entry.tags = tags;
    }
    final tname = _text(decoded['tname']);
    if (tname.isNotEmpty) widget.entry.category = tname;
    final cid = _asInt(decoded['cid']);
    if (cid > 0) widget.entry.cid = cid;
    final quality = _asInt(decoded['quality']);
    if (quality > 0) widget.entry.selectedQualityQn = quality;
    final duration = _asInt(decoded['duration_ms']);
    if (duration > 0) widget.entry.durationMs = duration;
    final width = _asInt(decoded['width']);
    final height = _asInt(decoded['height']);
    final orientation = _orientationFromSize(width, height);
    if (orientation.isNotEmpty) widget.entry.orientation = orientation;
  }

  Future<void> _fetchBiliTags() async {
    if (widget.entry.isDouyin || _tagsFetched) return;
    _tagsFetched = true;
    try {
      final raw = await bilibiliTagsJson(
        cookie: BilibiliSession.cookie ?? '',
        bvid: widget.entry.id,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final rawTags = decoded['tags'];
      if (rawTags is! List) return;
      final tags = rawTags
          .map((value) => value.toString().trim())
          .where((value) => value.isNotEmpty)
          .toList();
      if (tags.isNotEmpty) {
        widget.entry.tags = tags;
        if (mounted) setState(() {});
      }
    } catch (_) {
      _tagsFetched = false;
      // Tags are optional metadata and must never block playback.
    }
  }

  Future<String> _pickFastestBiliUrl(
    String primary,
    List<String> backups,
  ) async {
    final candidates = <String>{
      primary,
      ...backups,
    }.where((u) => u.isNotEmpty).toList();
    if (candidates.length <= 1)
      return candidates.isEmpty ? primary : candidates.first;

    final headers = _videoHeaders('bilibili');
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 700);
    final winner = Completer<String>();
    var pending = candidates.length;

    Future<void> probe(String url) async {
      try {
        final request = await client
            .getUrl(Uri.parse(url))
            .timeout(const Duration(milliseconds: 700));
        headers.forEach(request.headers.set);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-65535');
        final response = await request.close().timeout(
          const Duration(milliseconds: 900),
        );
        if (response.statusCode >= 200 && response.statusCode < 400) {
          // Wait for the first 64 KiB, not only response headers. A node can
          // answer headers quickly and then crawl; Bilibili CDN selectors
          // (e.g. bilibili-cdn-optimizer) therefore measure throughput, not
          // latency. The first probe to finish the range wins; we no longer
          // wait for the slowest mirror.
          await response.drain<void>();
          if (!winner.isCompleted) winner.complete(url);
        } else {
          await response.drain<void>();
        }
      } catch (_) {
        // Another CDN may still answer; the first successful response wins.
      } finally {
        pending -= 1;
        if (pending == 0 && !winner.isCompleted) {
          winner.complete(primary.isNotEmpty ? primary : candidates.first);
        }
      }
    }

    for (final url in candidates) {
      unawaited(probe(url));
    }
    final chosen = await winner.future.timeout(
      const Duration(milliseconds: 1100),
      onTimeout: () => primary.isNotEmpty ? primary : candidates.first,
    );
    client.close(force: true);
    if (chosen != primary) {
      debugPrint('[cache] bilibili faster CDN selected');
    }
    return chosen;
  }

  Future<VideoPlayerController> _acquireController({
    required String cacheKey,
    required String url,
    required Map<String, String> headers,
    Duration initializeTimeout = const Duration(seconds: 5),
  }) async {
    _poolOwnsController =
        Platform.isAndroid || Platform.operatingSystem == 'ohos';
    VideoPlayerController? controller;
    try {
      if (_poolOwnsController) {
        final pooled = await VideoPlayerPool.instance.acquire(
          key: cacheKey,
          url: url,
          headers: headers,
          viewType: feedVideoViewType,
        );
        controller = pooled.controller;
        if (pooled.needsInitialize) {
          await controller.initialize().timeout(initializeTimeout);
          VideoPlayerPool.instance.markInitialized(controller);
        }
      } else {
        controller = VideoPlayerController.networkUrl(
          Uri.parse(url),
          httpHeaders: headers,
          viewType: feedVideoViewType,
        );
        await controller.initialize().timeout(initializeTimeout);
      }
      return controller;
    } catch (_) {
      if (controller != null) {
        await _retireController(controller);
      }
      rethrow;
    }
  }

  Future<void> _retireController(VideoPlayerController controller) async {
    _trace('reel.retire_controller', {'retirePid': controller.playerId});
    _cancelFrameWatchdog();
    PlaybackReadiness.markNotReady(widget.entry.platform, widget.entry.id);
    controller.removeListener(_onVideoValue);
    try {
      await controller.pause();
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (_poolOwnsController) {
      // The native AVPlayer/texture belongs to the global pool; rebind it to
      // another page instead of disposing the decoder.
      VideoPlayerPool.instance.release(controller);
    } else {
      try {
        await controller.dispose();
      } catch (_) {}
    }
  }

  bool _biliCachedUrlMatchesQuality() {
    final direct = widget.entry.directVideoUrl;
    if (direct == null || direct.isEmpty) return false;
    if (AppSettings.quality.value == 'auto') return true;
    final selected = widget.entry.selectedQualityQn;
    return selected == 0 || selected == AppSettings.qualityQn;
  }

  bool _douyinCachedUrlMatchesQuality() {
    final direct = widget.entry.directVideoUrl;
    if (direct == null || direct.isEmpty) return false;
    if (AppSettings.quality.value == 'auto') return true;
    final gear = widget.entry.selectedQualityGear.toLowerCase();
    if (gear.isEmpty) return true;
    final actual = gear.contains('1080')
        ? 80
        : gear.contains('720')
        ? 64
        : (gear.contains('540') || gear.contains('480'))
        ? 32
        : 0;
    return actual == 0 || actual == AppSettings.qualityQn;
  }

  void _pinCacheKey(String key) {
    if (_cachePinnedKey == key) return;
    final previous = _cachePinnedKey;
    if (previous != null) {
      VideoCacheService.instance.unpin(previous);
      _cacheSeenKey = null;
    }
    _cachePinnedKey = key;
    VideoCacheService.instance.pin(key);
  }

  void _unpinCacheKey() {
    final key = _cachePinnedKey;
    if (key == null) return;
    _cachePinnedKey = null;
    _cacheSeenKey = null;
    VideoCacheService.instance.unpin(key);
  }

  bool _localCacheLooksTruncated(Duration duration) {
    if (!_usingLocalCache || _disableLocalCache) return false;
    final expected = widget.entry.durationMs;
    final actual = duration.inMilliseconds;
    // HAP AVPlayer can report only the prefetched range (first ~10s/3MiB)
    // as the whole media. A clearly shorter duration than the feed metadata
    // means the local proxy entry is incomplete: retry direct instead of
    // looping the preloaded fragment.
    return expected > 0 && actual > 0 && actual < expected * 0.6;
  }

  void _fallbackFromLocalCache() {
    if (_disableLocalCache || !_usingLocalCache || !mounted) return;
    debugPrint('[video-cache] playback error on local cache, retry direct');
    _disableLocalCache = true;
    _usingLocalCache = false;
    // The cached queue can be hours old. Refresh the platform URL as well as
    // dropping the cache: otherwise the direct retry uses the same expired CDN
    // URL that made the local proxy close the connection.
    widget.entry.directVideoUrl = null;
    if (widget.entry.isDouyin) _douyinUrlStale = true;
    final controller = _controller;
    final position = controller?.value.position ?? Duration.zero;
    _stopDwell();
    _controller = null;
    _resumePositionMs = position.inMilliseconds;
    _resumePaused = false;
    if (controller != null) unawaited(_retireController(controller));
    setState(() {
      _error = null;
      _loading = false;
    });
    scheduleMicrotask(_loadVideo);
  }

  Future<void> _loadVideo() async {
    if (widget.entry.isLive) return;
    final entry = widget.entry;
    if (_loading) return;
    _qualityPromptShown = false;
    final cacheKey = videoCacheKey(
      platform: entry.platform,
      id: entry.id,
      quality: AppSettings.qualityQn,
    );
    if (_cachePinnedKey != null && _cachePinnedKey != cacheKey) {
      _unpinCacheKey();
    }
    _loadedCacheKey = cacheKey;
    _frameReady = false;
    _activeReseekTimer?.cancel();
    _activeReseekTimer = null;
    _fastRestartTimer?.cancel();
    _fastRestartTimer = null;
    _preplayMuted = false;
    _preplayTimer?.cancel();
    PlaybackReadiness.markNotReady(widget.entry.platform, widget.entry.id);
    _trace('reel.load_start');
    setState(() {
      _loading = true;
      _error = null;
    });
    var usedCachedUrl = false;
    try {
      String url;
      if (entry.isDouyin) {
        if (_refreshColdStartDouyinUrl) {
          _refreshColdStartDouyinUrl = false;
          _douyinUrlStale = true;
        }
        var pending = entry.directVideoUrl ?? '';
        if (pending.isEmpty) _douyinUrlStale = true;
        if (pending.isNotEmpty &&
            !_needsDouyinResolve(pending) &&
            !_douyinCachedUrlMatchesQuality()) {
          pending = '';
          _douyinUrlStale = true;
        }
        var freshUrl = false;
        final needsRefresh = _douyinUrlStale;
        if (needsRefresh) {
          if (!await _refreshDouyinUrlForQuality()) {
            throw StateError('切换抖音清晰度失败');
          }
          pending = entry.directVideoUrl ?? '';
          freshUrl = true;
        }
        url = pending;
        if (url.isNotEmpty && !_needsDouyinResolve(url)) {
          usedCachedUrl = !freshUrl;
          if (usedCachedUrl) debugPrint('[cache] douyin direct ${entry.id}');
        }
        if (_needsDouyinResolve(url)) {
          url = await douyinResolveVideoUrl(url: url);
          entry.directVideoUrl = url;
          freshUrl = true;
          usedCachedUrl = false;
          widget.onEntryUpdated?.call();
          debugPrint('[cache] douyin resolved ${entry.id}');
        }
      } else if (_biliCachedUrlMatchesQuality() && !_refreshColdStartBiliUrl) {
        usedCachedUrl = true;
        final directHost =
            Uri.tryParse(widget.entry.directVideoUrl ?? '')?.host ?? '';
        final directAgeMs = widget.entry.directVideoUrlAt > 0
            ? DateTime.now().millisecondsSinceEpoch -
                  widget.entry.directVideoUrlAt
            : -1;
        debugPrint(
          '[cache] bilibili direct ${entry.id} host=$directHost '
          'age=${(directAgeMs / 1000).round()}s',
        );
        unawaited(_fetchBiliTags());
        url = entry.directVideoUrl!;
      } else {
        _refreshColdStartBiliUrl = false;
        unawaited(_fetchBiliTags());
        // The Bilibili recommendation feed includes cid. Passing it saves the
        // serial /x/web-interface/view request before playurl.
        final playBvid = entry.cid > 0 ? '${entry.id}|${entry.cid}' : entry.id;
        if (entry.cid > 0) {
          debugPrint('[cache] bilibili cid shortcut ${entry.id}');
        }
        final raw = await bilibiliVideoPlayJson(
          bvid: playBvid,
          qn: AppSettings.qualityQn,
          cookie: BilibiliSession.cookie ?? '',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _applyBiliMetadata(decoded);
        final primaryUrl = _text(decoded['video_url']);
        final backups = ((decoded['backup_urls'] as List?) ?? const [])
            .map((item) => _text(item))
            .where((item) => item.isNotEmpty)
            .toList();
        url = (widget.active || widget.preload)
            ? await _pickFastestBiliUrl(primaryUrl, backups)
            : primaryUrl;
        entry.directVideoUrl = url;
        entry.directVideoUrlAt = DateTime.now().millisecondsSinceEpoch;
        debugPrint('[cache] bilibili fetched ${entry.id}');
        final aid = _asInt(decoded['aid']);
        if (aid > 0) {
          entry.aid = aid;
          _scheduleCommentPrefetch();
        }
        final stat = decoded['stat'];
        if (stat is Map) {
          entry.likeCount = _asInt(stat['like']);
          entry.commentCount = _asInt(stat['reply']);
          entry.shareCount = _asInt(stat['share']);
        }
        widget.onEntryUpdated?.call();
      }
      if (url.isEmpty) throw StateError('empty video url');
      final videoHeaders = Map<String, String>.from(
        _videoHeaders(entry.platform),
      );
      if (_useDummyPreloadSurface && !widget.active && widget.preload) {
        // Native side uses this marker to attach a temporary texture surface
        // for offscreen prepare. Disabled by default: switching a prepared
        // player from dummy texture to the real XComponent was dropping the
        // first visible frame on HAP.
        videoHeaders['X-Tomuch-Preload'] = '1';
      }
      if (widget.prefetchOnly && !widget.active) {
        final shortVideo = entry.durationMs > 0 && entry.durationMs <= 10000;
        if (shortVideo) {
          final token = PlaybackGate.generation;
          unawaited(() async {
            if (!await PlaybackGate.waitForAllowed(token)) return;
            if (token != PlaybackGate.generation) return;
            await VideoCacheService.instance.prefetch(
              key: cacheKey,
              url: url,
              headers: videoHeaders,
              durationMs: entry.durationMs,
              lowPriority: true,
            );
          }());
        } else {
          debugPrint(
            '[prefetch] url-ready ${entry.platform}:${entry.id} '
            '(long video, skip byte prefetch)',
          );
        }
        if (mounted) {
          setState(() {
            _loading = false;
            _error = null;
          });
        }
        // The page may have moved into the decoded window while the URL was
        // resolving. In that case load the player now instead of leaving the
        // page on its cover.
        if (mounted && (widget.active || widget.preload)) {
          scheduleMicrotask(_loadVideo);
        }
        return;
      }
      var playbackUrl = url;
      var localUsed = false;
      final skipLocalCacheForPreload =
          Platform.operatingSystem == 'ohos' &&
          widget.preload &&
          !widget.active;
      if (skipLocalCacheForPreload) {
        // The player preloads from the direct URL. Byte prefetch is useful
        // only for short videos whose whole media fits in the local cache.
        if (entry.durationMs > 0 && entry.durationMs <= 10000) {
          unawaited(
            VideoCacheService.instance.prefetch(
              key: cacheKey,
              url: url,
              headers: videoHeaders,
              durationMs: entry.durationMs,
              lowPriority: true,
            ),
          );
        }
      }
      // The byte cache only prefetches the first ~10 seconds. A partial MP4
      // served through the local proxy can be mistaken for the whole media on
      // HAP, which makes the player loop that prefix and freezes the progress
      // bar. Only take the cache path when the whole item fits in the warm
      // window; longer/unknown durations stream directly from the CDN.
      final cacheCanHoldWholeVideo =
          entry.durationMs > 0 && entry.durationMs <= 10000;
      if (!_disableLocalCache &&
          !skipLocalCacheForPreload &&
          cacheCanHoldWholeVideo) {
        final local = await VideoCacheService.instance.localUrl(
          key: cacheKey,
          url: url,
          headers: videoHeaders,
        );
        if (local != null) {
          playbackUrl = local;
          localUsed = true;
          unawaited(
            VideoCacheService.instance.prefetch(
              key: cacheKey,
              url: url,
              headers: videoHeaders,
              durationMs: entry.durationMs,
            ),
          );
        }
      }
      _usingLocalCache = localUsed;
      final controller = await _acquireController(
        cacheKey: cacheKey,
        url: playbackUrl,
        headers: videoHeaders,
        initializeTimeout: (widget.preload && !widget.active)
            ? const Duration(seconds: 5)
            : (usedCachedUrl || localUsed)
            ? const Duration(milliseconds: 2500)
            : const Duration(seconds: 5),
      );
      _activeInitRetries = 0;
      await controller.setLooping(!AppSettings.autoplayNext.value);
      final resumeMs = _resumePositionMs;
      final resumePaused = _resumePaused;
      _resumePositionMs = 0;
      _resumePaused = false;
      if (resumeMs > 0) {
        final durationMs = controller.value.duration.inMilliseconds;
        final target = durationMs > 0 && resumeMs > durationMs
            ? durationMs
            : resumeMs;
        try {
          await controller.seekTo(Duration(milliseconds: target));
        } catch (_) {
          // Keep playing from the start if the stream cannot seek yet.
        }
      } else {
        // Mirror the web player's "preload + seek(0)" trick: initialization
        // alone can leave the native surface on a poster frame, while a seek
        // forces the decoder to produce the first frame for the preloaded page.
        try {
          await controller.seekTo(Duration.zero);
        } catch (_) {}
      }
      controller.addListener(_onVideoValue);
      try {
        await controller.setPlaybackSpeed(widget.speedController.speed.value);
      } catch (_) {
        // Playback still works if a platform build lacks speed support.
      }
      if (!mounted) {
        await _retireController(controller);
        return;
      }
      if (!widget.active && !widget.preload) {
        await _retireController(controller);
        if (mounted) setState(() => _loading = false);
        return;
      }
      if (widget.active) {
        _pinCacheKey(cacheKey);
      }
      _autoplayHandled = false;
      _trace('reel.controller_ready', {'pooled': _poolOwnsController});
      setState(() {
        _controller = controller;
        _loading = false;
      });
      _startMutedPreplay();
      assert(() {
        debugPrint(
          '[preload] ready ${widget.entry.platform}:${widget.entry.id} active=${widget.active}',
        );
        return true;
      }());
      if (widget.active && !_frameReady) {
        _scheduleFastRestart(2000);
      }
      if (widget.active && !resumePaused) {
        if (_appActive && _routeActive && !_pageRouteCovered) {
          _routePaused = false;
          _pageRoutePaused = false;
          _trace('reel.play_after_ready');
          await controller.play();
          _trace('reel.play_after_ready_done');
        } else {
          if (!_appActive) _backgroundPaused = true;
          if (!_routeActive) _routePaused = true;
          if (_pageRouteCovered) _pageRoutePaused = true;
        }
      }
      if (_longPressing && widget.active) {
        unawaited(_applyBoostSpeed(controller));
      }
      if (_qualityReloadPending) {
        _qualityReloadPending = false;
        unawaited(_reloadCurrentForQuality());
      }
    } catch (e) {
      _trace('reel.load_error', {'error': e.toString()});
      if (!mounted) return;
      if (widget.prefetchOnly && !widget.active) {
        // A far byte-prefetch is best effort. Keep the page's cover and let
        // the normal load path retry if the user swipes onto it.
        _prefetchIssued = false;
        setState(() {
          _loading = false;
          _error = null;
        });
        return;
      }
      if (_usingLocalCache && !_disableLocalCache) {
        debugPrint('[video-cache] init failed on local cache, retry direct');
        _disableLocalCache = true;
        _usingLocalCache = false;
        setState(() {
          _error = null;
          _loading = false;
        });
        scheduleMicrotask(_loadVideo);
        return;
      }
      if (usedCachedUrl) {
        // Cached direct URLs can expire. Drop the URL and retry once through
        // the normal platform resolver instead of showing a dead player.
        entry.directVideoUrl = null;
        if (entry.isDouyin) _douyinUrlStale = true;
        setState(() {
          _error = null;
          _loading = false;
        });
        scheduleMicrotask(_loadVideo);
        return;
      }
      if (widget.active && _activeInitRetries < 1) {
        // A platform-view surface may still be reattaching after a fast swipe.
        // Recreate the controller once instead of leaving the page on a
        // spinner forever.
        _activeInitRetries++;
        debugPrint('[video] active init failed, retry once: $e');
        setState(() {
          _error = null;
          _loading = false;
        });
        scheduleMicrotask(_loadVideo);
        return;
      }
      setState(() {
        _error = _shortError(e);
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _stopDwell();
    _cancelFrameWatchdog();
    _activeReelStates.remove(this);
    WidgetsBinding.instance.removeObserver(this);
    appPageRouteTracker.top.removeListener(_handleTopPageRouteChanged);
    final route = _reelRoute;
    if (route != null) {
      pageRouteObserver.unsubscribe(this);
      _reelRoute = null;
    }
    widget.commentsCloseSignal?.removeListener(_handleCommentsCloseSignal);
    _cancelPreload();
    _cancelCommentPrefetch();
    _firstFrameSubscription?.cancel();
    _activeReseekTimer?.cancel();
    _unpinCacheKey();
    widget.speedController.speed.removeListener(_onSpeedChanged);
    widget.speedController.locked.removeListener(_onLockChanged);
    AppSettings.autoplayNext.removeListener(_onAutoplayChanged);
    AppSettings.quality.removeListener(_onQualitySettingChanged);
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(_retireController(controller));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_appActive == active) return;
    _appActive = active;
    if (!widget.active) {
      if (!active) {
        _cancelPreload();
        _cancelCommentPrefetch();
      } else if (widget.preload) {
        _schedulePreload();
      }
      return;
    }
    if (active) {
      _resumeIfVisible();
      _scheduleCommentPrefetch();
    } else {
      _cancelCommentPrefetch();
      _stopDwell();
      final controller = _controller;
      if (controller != null && controller.value.isInitialized) {
        if (controller.value.isPlaying) _backgroundPaused = true;
        unawaited(controller.pause());
      }
    }
  }

  void _startDwell() {
    if (_dwellRunning || !_appActive || !widget.active) return;
    final controller = _controller;
    if (controller == null || !controller.value.isPlaying) return;
    _dwellWatch
      ..reset()
      ..start();
    _dwellRunning = true;
  }

  void _stopDwell() {
    if (!_dwellRunning) return;
    _dwellWatch.stop();
    final elapsed = _dwellWatch.elapsedMilliseconds;
    _dwellRunning = false;
    if (elapsed < 250) return;
    final controller = _controller;
    VideoStats.record(
      info: widget.entry.toStatInfo(),
      dwellMs: elapsed,
      positionMs: controller?.value.position.inMilliseconds ?? 0,
      durationMs: controller?.value.duration.inMilliseconds ?? 0,
    );
  }

  void _togglePlay() {
    final controller = _controller;
    if (controller == null) return;
    _trace('reel.toggle_play', {'wasPlaying': controller.value.isPlaying});
    if (controller.value.isPlaying) {
      controller.pause();
    } else {
      controller.play();
    }
    if (mounted) setState(() {});
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_commentsOpen) return;
    if (_pointers.isEmpty) {
      _primaryDownPosition = event.localPosition;
      _rawSwipeStartY = event.localPosition.dy;
      _rawSwipePointer = event.pointer;
      _rawSwipeStartMs = DateTime.now().millisecondsSinceEpoch;
      _rawSwipeTriggered = false;
    }
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) {
      final values = _pointers.values.take(2).toList();
      _pinchStartDistance = (values[0] - values[1]).distance;
      _cleanGestureHandled = false;
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 1 &&
        event.pointer == _rawSwipePointer &&
        !_rawSwipeTriggered &&
        !_commentsOpen &&
        !_longPressing &&
        !_centerLongPressing &&
        (_rawSwipeStartY != null)) {
      final dy = event.localPosition.dy - _rawSwipeStartY!;
      if (dy < -110 && widget.onSwipeNext != null) {
        _rawSwipeTriggered = true;
        widget.onSwipeNext!.call();
      } else if (dy > 110 && widget.onSwipePrevious != null) {
        _rawSwipeTriggered = true;
        widget.onSwipePrevious!.call();
      }
    }
    if (_commentsOpen || _cleanGestureHandled || _pointers.length < 2) return;
    final start = _pinchStartDistance;
    if (start == null || start <= 0) return;
    final values = _pointers.values.take(2).toList();
    final current = (values[0] - values[1]).distance;
    final scale = current / start;
    if (!widget.cleanMode && scale > 1.12) {
      _cleanGestureHandled = true;
      widget.onCleanModeChanged?.call(true);
    } else if (widget.cleanMode && scale < 0.88) {
      _cleanGestureHandled = true;
      widget.onCleanModeChanged?.call(false);
    }
  }

  void _handlePointerUp(PointerEvent event) {
    final wasRawSwipePointer = event.pointer == _rawSwipePointer;
    final startY = _rawSwipeStartY;
    if (wasRawSwipePointer &&
        event is PointerUpEvent &&
        !_rawSwipeTriggered &&
        startY != null &&
        !_commentsOpen &&
        !_longPressing &&
        !_centerLongPressing) {
      final dy = event.localPosition.dy - startY;
      final elapsed = DateTime.now().millisecondsSinceEpoch - _rawSwipeStartMs;
      if (elapsed <= 900 && dy < -110 && widget.onSwipeNext != null) {
        _rawSwipeTriggered = true;
        widget.onSwipeNext!.call();
      } else if (elapsed <= 900 && dy > 110 && widget.onSwipePrevious != null) {
        _rawSwipeTriggered = true;
        widget.onSwipePrevious!.call();
      }
    }
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) _pinchStartDistance = null;
    if (_pointers.isEmpty) {
      _cleanGestureHandled = false;
      _primaryDownPosition = null;
      _rawSwipeStartY = null;
      _rawSwipePointer = null;
      _rawSwipeTriggered = false;
    }
  }

  Future<void> _applyBoostSpeed(VideoPlayerController controller) async {
    await _notifyVideoSpeedBoost(true, _preLongSpeed);
    if (!mounted || !_longPressing) return;
    await controller.setPlaybackSpeed(2.0);
  }

  void _beginSideSpeedBoost() {
    if (_longPressing) return;
    setState(() {
      _longPressing = true;
      _centerLongPressing = false;
      _startedLocked = widget.speedController.locked.value;
      _longPressAction = null;
      _preLongSpeed = widget.speedController.speed.value;
    });
    // A held 2x boost is a continuous gesture; use the lighter selection tick
    // instead of a full impact so it does not feel like a notification buzz.
    unawaited(_selectionHaptic());
    widget.onImmersiveChanged?.call(true);
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      unawaited(_applyBoostSpeed(controller));
      if (!controller.value.isPlaying) {
        unawaited(controller.play());
      }
    }
  }

  void _beginSpeedBoostFromExternal() {
    if (!widget.active || widget.entry.isLive || _commentsOpen) return;
    if (_longPressing || _centerLongPressing) return;
    _beginSideSpeedBoost();
  }

  void _updateSpeedBoostDragFromExternal(double dy) {
    if (!_longPressing || _centerLongPressing || _longPressAction != null) {
      return;
    }
    if (dy > 60) {
      setState(
        () => _longPressAction = _startedLocked
            ? _LongPressSpeedAction.unlock
            : _LongPressSpeedAction.lock,
      );
    }
  }

  void _finishSideSpeedBoost({bool applyAction = true}) {
    if (!_longPressing) return;
    final controller = _controller;
    final action = _longPressAction;
    final startedLocked = _startedLocked;
    final restore = _preLongSpeed;
    setState(() {
      _longPressing = false;
      _startedLocked = false;
      _longPressAction = null;
    });
    widget.onImmersiveChanged?.call(false);
    unawaited(_notifyVideoSpeedBoost(false));
    if (applyAction && startedLocked) {
      if (action == _LongPressSpeedAction.unlock) {
        widget.speedController.unlock();
      }
    } else if (applyAction && action == _LongPressSpeedAction.lock) {
      widget.speedController.lock(restore);
    } else if (controller != null) {
      unawaited(controller.setPlaybackSpeed(restore));
    }
  }

  void _endSpeedBoostFromExternal() {
    _finishSideSpeedBoost();
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (_commentsOpen) return;
    final width = MediaQuery.sizeOf(context).width;
    final downX = (_primaryDownPosition ?? details.localPosition).dx;
    final isSide = downX <= width * 0.2 || downX >= width * 0.8;
    if (!isSide) {
      setState(() => _centerLongPressing = true);
      unawaited(_lightImpactHaptic());
      unawaited(_openPlayerSettings());
      return;
    }
    _beginSideSpeedBoost();
  }

  void _handleLongPressMove(LongPressMoveUpdateDetails details) {
    if (_centerLongPressing || !_longPressing || _longPressAction != null) {
      return;
    }
    if (details.localOffsetFromOrigin.dy > 60) {
      setState(
        () => _longPressAction = _startedLocked
            ? _LongPressSpeedAction.unlock
            : _LongPressSpeedAction.lock,
      );
    }
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (_centerLongPressing) {
      if (mounted) setState(() => _centerLongPressing = false);
      return;
    }
    _finishSideSpeedBoost();
  }

  void _handleLongPressCancel() {
    if (_centerLongPressing) {
      if (mounted) setState(() => _centerLongPressing = false);
      return;
    }
    if (!_longPressing) return;
    _finishSideSpeedBoost(applyAction: false);
  }

  Future<void> _toggleFollow() async {
    if (_followBusy) return;
    final entry = widget.entry;
    if (entry.authorId.isEmpty) {
      _showMessage('作者信息缺失');
      return;
    }
    if (entry.isDouyin) {
      if (!DouyinSession.isLoggedIn) {
        _showMessage('请先在「我的」登录抖音');
        return;
      }
      if (!DouyinSession.hasTicketGuard) {
        _showMessage(DouyinSession.ticketGuardMissingMessage);
        return;
      }
      setState(() => _followBusy = true);
      final next = !entry.authorFollowed;
      try {
        final raw = await douyinFollowJson(
          secUserId: entry.authorId,
          userId: entry.authorUid,
          follow: next,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        if (decoded['ok'] == true) {
          entry.authorFollowed = next;
          _showMessage(next ? '已关注' : '已取消关注');
        } else {
          _showMessage('关注失败：${decoded['message'] ?? ''}');
        }
      } catch (e) {
        _showMessage('关注失败：${_shortError(e)}');
      } finally {
        if (mounted) setState(() => _followBusy = false);
      }
      return;
    }
    final cookie = BilibiliSession.cookie;
    final csrf = BilibiliSession.csrf;
    if (cookie == null || cookie.isEmpty || csrf == null || csrf.isEmpty) {
      _showMessage('请先在「我的」登录 B站');
      return;
    }
    setState(() => _followBusy = true);
    final next = !entry.authorFollowed;
    try {
      final raw = await bilibiliFollowJson(
        cookie: cookie,
        csrf: csrf,
        mid: entry.authorId,
        follow: next,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final code = _asInt(decoded['code']);
      if (code == 0) {
        entry.authorFollowed = next;
        _showMessage(next ? '已关注' : '已取消关注');
      } else {
        _showMessage('关注失败：${decoded['message'] ?? code}');
      }
    } catch (e) {
      _showMessage('关注失败：${_shortError(e)}');
    } finally {
      if (mounted) setState(() => _followBusy = false);
    }
  }

  Future<void> _share() async {
    final entry = widget.entry;
    final url = entry.isDouyin
        ? 'https://www.douyin.com/video/${entry.id}'
        : 'https://www.bilibili.com/video/${entry.id}';
    final shareText = [
      if (entry.title.trim().isNotEmpty) entry.title.trim(),
      if (entry.authorName.trim().isNotEmpty) '@${entry.authorName.trim()}',
      url,
    ].join('\n');
    final action = await showModalBottomSheet<_ShareAction>(
      context: context,
      backgroundColor: AppColors.transparent,
      useSafeArea: true,
      builder: (sheetContext) =>
          _ShareActionSheet(platform: entry.platform, title: entry.title),
    );
    if (!mounted || action == null) return;
    if (action == _ShareAction.copy) {
      await Clipboard.setData(ClipboardData(text: url));
      _showMessage('视频链接已复制');
      return;
    }
    final platform = action == _ShareAction.bilibili ? 'bilibili' : 'douyin';
    final friend = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ShareFriendPicker(
        platform: platform,
        text: shareText,
        biliCard:
            platform == 'bilibili' &&
                entry.platform == 'bilibili' &&
                entry.title.trim().isNotEmpty
            ? {
                'author': entry.authorName,
                'headline': '',
                'id': entry.aid,
                'source': 5,
                'thumb': entry.cover,
                'title': entry.title,
                'url': url,
                'bvid': entry.id,
              }
            : null,
      ),
    );
    if (!mounted) return;
    if (friend != null && friend.isNotEmpty) {
      _showMessage('视频已转发给 $friend');
    }
  }

  Future<void> _openAuthor() async {
    if (widget.entry.authorId.isEmpty) {
      _showMessage('作者信息缺失');
      return;
    }
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      await controller.pause();
    }
    if (!mounted || !widget.active) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _stopDwell();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AuthorProfilePage(seed: widget.entry),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (widget.active) {
      _startDwell();
      await _controller?.play();
    }
  }

  Future<void> _openSearch() async {
    final action = widget.onSearch;
    if (action == null) return;
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      await controller.pause();
    }
    if (!mounted || !widget.active) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _stopDwell();
    await action();
    if (!mounted) return;
    setState(() {});
    if (widget.active) {
      _startDwell();
      await _controller?.play();
    }
  }

  Future<void> _toggleFavorite() async {
    final nowFavorited = await FavoriteStore.toggle(widget.entry.toCacheJson());
    if (!mounted) return;
    _showMessage(nowFavorited ? '已收藏（本地）' : '已取消收藏');
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _toggleLike() async {
    if (_likeBusy) return;
    await _applyLike(!widget.entry.liked);
  }

  void _handleDoubleTap() {
    if (!widget.active || _commentsOpen || widget.cleanMode || _likeBusy) {
      return;
    }
    final position = _doubleTapPosition;
    if (position != null) {
      final size = MediaQuery.sizeOf(context);
      final topInset = MediaQueryData.fromView(View.of(context))
          .viewPadding
          .top;
      // Double-tap is a video-body gesture. Keep the top bar and the vertical
      // action rail (avatar, follow, like, comment, share) out of its area.
      if (position.dy < topInset + 76 || position.dx > size.width - 84) {
        return;
      }
    }
    if (widget.entry.liked) {
      _playLikeBurst();
      return;
    }
    unawaited(_applyLike(true));
  }

  void _playLikeBurst() {
    if (!mounted) return;
    setState(() => _likeBurstSerial++);
  }

  Future<void> _applyLike(bool target) async {
    if (_likeBusy) return;
    final entry = widget.entry;
    if (target == entry.liked) {
      if (target) _playLikeBurst();
      return;
    }
    String? cookie;
    String? csrf;
    if (entry.isDouyin) {
      if (!DouyinSession.isLoggedIn) {
        _showMessage('请先在「我的」登录抖音');
        return;
      }
      if (!DouyinSession.hasTicketGuard) {
        _showMessage(DouyinSession.ticketGuardMissingMessage);
        return;
      }
    } else {
      cookie = BilibiliSession.cookie;
      csrf = BilibiliSession.csrf;
      if (cookie == null || cookie.isEmpty || csrf == null || csrf.isEmpty) {
        _showMessage('请先在「我的」登录 B站');
        return;
      }
    }

    final previousLiked = entry.liked;
    final previousCount = entry.likeCount;
    final previousKnown = entry.likeStateKnown;
    _likeMutationSeq++;
    entry.liked = target;
    entry.likeCount += target ? 1 : -1;
    if (entry.likeCount < 0) entry.likeCount = 0;
    entry.likeStateKnown = true;
    if (target) _playLikeBurst();
    setState(() => _likeBusy = true);

    void rollback() {
      entry.liked = previousLiked;
      entry.likeCount = previousCount;
      entry.likeStateKnown = previousKnown;
    }

    try {
      if (entry.isDouyin) {
        final raw = await douyinLikeJson(awemeId: entry.id, like: target);
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        if (decoded['ok'] != true) {
          rollback();
          _showMessage('点赞失败：${decoded['message'] ?? ''}');
        }
      } else {
        final raw = await bilibiliLikeJson(
          cookie: cookie!,
          csrf: csrf!,
          bvid: entry.id,
          like: target,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final code = _asInt(decoded['code']);
        if (code == 0) {
          // Server accepted the optimistic target.
        } else if (code == 65006) {
          entry.liked = true;
          entry.likeCount = previousCount;
          entry.likeStateKnown = true;
        } else if (code == 65004) {
          entry.liked = false;
          entry.likeCount = previousCount;
          entry.likeStateKnown = true;
        } else {
          rollback();
          _showMessage('点赞失败：${decoded['message'] ?? code}');
        }
      }
    } catch (e) {
      rollback();
      _showMessage('点赞失败：${_shortError(e)}');
    } finally {
      if (mounted) {
        setState(() => _likeBusy = false);
      } else {
        _likeBusy = false;
      }
    }
  }

  Future<void> _openPlayerSettings() async {
    if (_settingsOpen) return;
    _settingsOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppColors.transparent,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => PlayerSettingsSheet(
          speedController: widget.speedController,
          onEnterCleanMode: widget.cleanMode
              ? null
              : () {
                  Navigator.of(sheetContext).pop();
                  widget.onCleanModeChanged?.call(true);
                },
        ),
      );
    } finally {
      _settingsOpen = false;
    }
  }

  void _openComments() {
    if (_commentsOpen) {
      _closeComments();
      return;
    }
    _cancelCommentPrefetch();
    _trace('reel.comments_open');
    setState(() {
      _commentsOpen = true;
      _commentsSheetMounted = true;
    });
    widget.onCommentsOpenChanged?.call(true);
  }

  void _closeComments() {
    if (!_commentsOpen) return;
    FocusScope.of(context).unfocus();
    _trace('reel.comments_close');
    setState(() {
      _commentsOpen = false;
    });
    widget.onCommentsOpenChanged?.call(false);
    _scheduleCommentPrefetch();
  }

  /// Comments keep their loaded pages, expanded replies, scroll position and
  /// draft only while the same video stays mounted. Leaving the video (swipe,
  /// channel switch, auto-next, tab switch) invalidates that memory; returning
  /// to the same entry must start from a fresh first page.
  void _resetCommentsForVideoSwitch() {
    if (!_commentsOpen && !_commentsSheetMounted && !_commentsExpanded) return;
    final wasOpen = _commentsOpen;
    _commentsOpen = false;
    _commentsSheetMounted = false;
    _commentsExpanded = false;
    if (wasOpen) {
      if (mounted) FocusScope.of(context).unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onCommentsOpenChanged?.call(false);
      });
    }
  }

  void _toggleCommentsExpanded() {
    if (!_commentsOpen) return;
    setState(() => _commentsExpanded = !_commentsExpanded);
  }

  void _handleCommentsCloseSignal() {
    if (_commentsOpen) _closeComments();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.entry.isLive) return _buildLiveFeedCard(context);
    final entry = widget.entry;
    final controller = _controller;
    final rawVideoSize = controller != null && controller.value.isInitialized
        ? controller.value.size
        : null;
    final initialized = rawVideoSize != null;
    final hasVideoSize =
        rawVideoSize != null &&
        rawVideoSize.width > 0 &&
        rawVideoSize.height > 0;
    // The HCPP/AVPlayer path emits initialized before the first video frame (and
    // sometimes before metadata probing succeeds), so its initial Size can be
    // 0x0. Layout must not collapse the platform view to zero; use the feed's
    // known orientation until a real frame size arrives.
    final fallbackSize = entry.orientation == 'landscape'
        ? const Size(16, 9)
        : (entry.isDouyin ? const Size(9, 16) : const Size(16, 9));
    final videoSize = hasVideoSize ? rawVideoSize : fallbackSize;
    final showVideo =
        controller != null &&
        initialized &&
        (widget.active || !widget.preload || widget.preloadSurface);
    final frameReady = showVideo && _frameReady;
    final landscape = videoSize.width > videoSize.height;
    final letterbox = landscape || _commentsOpen;
    final title = entry.title.isEmpty ? '无标题' : entry.title;

    final badgeText = _startedLocked
        ? (_longPressAction == _LongPressSpeedAction.unlock
              ? '2x 已锁定 · 松手取消'
              : '2x 已锁定 · 下滑取消')
        : (_longPressAction == _LongPressSpeedAction.lock
              ? '2x 播放中 · 松手锁定'
              : '2x 播放中 · 下滑锁定');
    final badgeIcon = _startedLocked
        ? (_longPressAction == _LongPressSpeedAction.unlock
              ? Icons.lock_open
              : Icons.lock_outline)
        : Icons.fast_forward;

    final screenHeight = MediaQuery.sizeOf(context).height;
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final collapsedCommentsHeight = screenHeight < 600
        ? screenHeight * 0.7
        : (screenHeight * 0.68).clamp(320.0, screenHeight * 0.74);
    // When the composer keyboard is up, cap the sheet so its title and close
    // button stay below the status bar instead of sliding under the clock.
    final availableCommentsHeight =
        (screenHeight - topInset - keyboardInset - 8)
            .clamp(0.0, screenHeight)
            .toDouble();
    final commentsHeight = _commentsExpanded && keyboardInset == 0
        ? availableCommentsHeight
        : (collapsedCommentsHeight < availableCommentsHeight
              ? collapsedCommentsHeight
              : availableCommentsHeight);
    final video = Listener(
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerUp,
      child: GestureDetector(
        onTap: widget.cleanMode
            ? () => widget.onCleanModeChanged?.call(false)
            : (_commentsOpen
                  ? _closeComments
                  : (widget.feedFullscreen
                        ? (widget.onFeedChromeTap ?? () {})
                        : _togglePlay)),
        onDoubleTapDown: (details) {
          _doubleTapPosition = details.localPosition;
        },
        onDoubleTap: _handleDoubleTap,
        onLongPressStart: _handleLongPressStart,
        onLongPressMoveUpdate: _handleLongPressMove,
        onLongPressEnd: _handleLongPressEnd,
        onLongPressCancel: _handleLongPressCancel,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (!initialized)
              _buildCoverLayer(letterbox: letterbox, size: videoSize),
            if (controller != null && controller.value.isInitialized)
              _buildVideoLayer(controller!, letterbox, videoSize),
            // AVPlayer reports initialized before the first frame is decoded on
            // the HCPP path. Keep the cover above that black window until
            // playback actually starts, so a swipe never exposes a black hole.
            if (showVideo && !frameReady)
              Positioned.fill(
                child: IgnorePointer(
                  child: _buildCoverLayer(
                    letterbox: letterbox,
                    size: videoSize,
                  ),
                ),
              ),
            // On HarmonyOS the native XComponent above owns the hit-test path
            // for the video area; ancestor taps are not delivered reliably.
            // Put a normal Flutter gesture layer above the platform view (but
            // below the controls) so tap/double-tap/long-press stay responsive.
            if (controller != null &&
                (controller.viewType == VideoViewType.platformView ||
                    videoRenderPolicy.useNativeSurface))
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.cleanMode
                      ? () => widget.onCleanModeChanged?.call(false)
                      : (_commentsOpen
                            ? _closeComments
                            : (widget.feedFullscreen
                                  ? (widget.onFeedChromeTap ?? () {})
                                  : _togglePlay)),
                  onDoubleTapDown: (details) {
                    _doubleTapPosition = details.localPosition;
                  },
                  onDoubleTap: _handleDoubleTap,
                  onLongPressStart: _handleLongPressStart,
                  onLongPressMoveUpdate: _handleLongPressMove,
                  onLongPressEnd: _handleLongPressEnd,
                  onLongPressCancel: _handleLongPressCancel,
                ),
              ),
            Positioned.fill(
              child: IgnorePointer(
                ignoring:
                    _longPressing ||
                    widget.cleanMode ||
                    (widget.feedFullscreen && !widget.feedChromeVisible),
                child: AnimatedOpacity(
                  opacity:
                      _longPressing ||
                          widget.cleanMode ||
                          (widget.feedFullscreen && !widget.feedChromeVisible)
                      ? 0
                      : 1,
                  duration: const Duration(milliseconds: 120),
                  child: _buildVideoControls(context, title),
                ),
              ),
            ),
            if (_likeBurstSerial > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey<int>(_likeBurstSerial),
                      tween: Tween<double>(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 700),
                      curve: Curves.easeOutCubic,
                      builder: (context, t, child) {
                        final scale =
                            0.55 + 1.45 * Curves.easeOutBack.transform(t);
                        final opacity = t < 0.65
                            ? 1.0
                            : (1 - (t - 0.65) / 0.35).clamp(0.0, 1.0);
                        return Opacity(
                          opacity: opacity,
                          child: Transform.scale(scale: scale, child: child),
                        );
                      },
                      child: const Icon(
                        Icons.favorite,
                        color: AppColors.redAccent,
                        size: 96,
                      ),
                    ),
                  ),
                ),
              ),
            if (_loading && entry.cover.isEmpty)
              const Center(
                child: CircularProgressIndicator(color: AppColors.white),
              ),
            if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '播放失败：$_error',
                        style: const TextStyle(color: AppColors.white),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: _loading
                            ? null
                            : () {
                                setState(() {
                                  _error = null;
                                  _loading = false;
                                });
                                unawaited(_loadVideo());
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.white,
                          side: const BorderSide(color: AppColors.white38),
                        ),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_longPressing)
              Positioned(
                top: 8,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.black54,
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              badgeIcon,
                              color: AppColors.white,
                              size: AppIconSize.xs,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              badgeText,
                              style: const TextStyle(
                                color: AppColors.white,
                                fontSize: AppTextSize.label,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedPadding(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.only(bottom: _commentsOpen ? commentsHeight : 0),
          child: video,
        ),
        // Keep the sheet mounted after its first open so expanded reply
        // threads, loaded pages, draft text and scroll position survive
        // closing comments to watch the video and opening them again.
        if (_commentsSheetMounted)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: commentsHeight,
            child: Offstage(
              offstage: !_commentsOpen,
              child: IgnorePointer(
                ignoring: !_commentsOpen,
                child: RepaintBoundary(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: keyboardInset),
                    child: GlassPanel(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(AppRadius.sheetLarge),
                      ),
                      blur: 30,
                      child: CommentsSheet(
                        item: widget.entry,
                        onClose: _closeComments,
                        onOpenLogin: widget.onOpenLogin,
                        onToggleExpand: _toggleCommentsExpanded,
                        expanded: _commentsExpanded,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildLiveFeedCard(BuildContext context) {
    return _LiveFeedCard(
      entry: widget.entry,
      active: widget.active,
      onOpen: widget.onOpenLive,
    );
  }

  Widget _buildCoverLayer({required bool letterbox, required Size size}) {
    final fit = letterbox ? BoxFit.contain : BoxFit.cover;
    final image = widget.entry.cover.isNotEmpty
        ? Image.network(
            widget.entry.cover,
            fit: fit,
            cacheWidth: 1080,
            headers: _imageHeaders(widget.entry.platform),
            errorBuilder: (_, _, _) => const ColoredBox(color: AppColors.black),
          )
        : const ColoredBox(color: AppColors.black);
    if (!letterbox) {
      return SizedBox.expand(child: image);
    }
    return ColoredBox(
      color: AppColors.black,
      child: Center(
        child: AspectRatio(aspectRatio: size.width / size.height, child: image),
      ),
    );
  }

  Widget _buildVideoLayer(
    VideoPlayerController controller,
    bool letterbox,
    Size fallbackSize,
  ) {
    final raw = controller.value.size;
    final size = raw.width > 0 && raw.height > 0 ? raw : fallbackSize;
    final platformView = controller.viewType == VideoViewType.platformView;
    final video = videoRenderPolicy.useNativeSurface
        ? AndroidVideoSurface(playerId: controller.playerId)
        : VideoPlayer(controller);
    final nativeSurface = videoRenderPolicy.useNativeSurface || platformView;
    if (letterbox) {
      // Landscape videos (and the comments-open layout) keep the whole frame
      // visible; the native players are configured to crop only when the view
      // is larger than the video aspect.
      return Center(
        child: AspectRatio(aspectRatio: size.width / size.height, child: video),
      );
    }
    if (nativeSurface) {
      // Portrait feed is full-bleed: give the native surface the whole page
      // and let its renderer center-crop (Android RESIZE_MODE_ZOOM / OHOS
      // AVPlayer FIT_CROP), matching Douyin's edge-to-edge layout.
      return SizedBox.expand(child: video);
    }
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(width: size.width, height: size.height, child: video),
      ),
    );
  }

  Widget _buildVideoControls(BuildContext context, String title) {
    if (_commentsOpen) {
      // The comment sheet asks for a clean video area: hide title, author,
      // progress, top controls and the right-side like/comment/share rail.
      return const SizedBox.shrink();
    }
    final entry = widget.entry;
    final controller = _controller;
    // Anchor the rail by top in portrait so collapsing the bottom nav during
    // long-press/immersive mode cannot move it. Net position is the old rail
    // raised by one tenth of the viewport (the previous 1/5 raise was too high).
    final viewport = MediaQuery.sizeOf(context);
    final isLandscape = viewport.width > viewport.height;
    final useTopAnchor =
        isLandscape ||
        (viewport.height >= 600 && viewport.height >= viewport.width);
    final railTop = isLandscape
        ? (viewport.height * 0.18).clamp(64.0, 96.0)
        : viewport.height * 0.33;
    final topics = entry.tags
        .where((tag) => tag.isNotEmpty && !title.contains(tag))
        .take(4)
        .toList();
    final description = _hasMeaningfulCaption(entry.description, title)
        ? entry.description.trim()
        : '';
    const titleStyle = TextStyle(
      color: AppColors.white,
      fontSize: AppTextSize.subtitle,
      fontWeight: FontWeight.w700,
      height: 1.3,
      shadows: [Shadow(blurRadius: 6, color: AppColors.black)],
    );
    final titlePainter = TextPainter(
      text: TextSpan(text: title, style: titleStyle),
      maxLines: 2,
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: viewport.width - 96);
    final titleOverflow = titlePainter.didExceedMaxLines;
    titlePainter.dispose();
    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.onSearch != null || widget.onFeedFullscreenToggle != null)
          Positioned(
            top: 8,
            right: 12,
            child: SafeArea(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.onSearch != null)
                    _SearchButton(onTap: () => unawaited(_openSearch())),
                  if (widget.onSearch != null &&
                      widget.onFeedFullscreenToggle != null)
                    const SizedBox(width: AppSpacing.xs),
                  if (widget.onFeedFullscreenToggle != null)
                    _SearchButton(
                      onTap: widget.onFeedFullscreenToggle!,
                      icon: widget.feedFullscreen
                          ? Icons.fullscreen_exit
                          : Icons.fullscreen,
                      label: widget.feedFullscreen ? '退出全屏' : '全屏',
                    ),
                ],
              ),
            ),
          ),
        if (controller != null &&
            controller.value.isInitialized &&
            widget.active &&
            !widget.cleanMode)
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: controller,
                builder: (context, value, child) {
                  if (value.isPlaying) return const SizedBox.shrink();
                  return Center(
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: const BoxDecoration(
                        color: AppColors.scrimSoft,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: AppColors.white,
                        size: 34,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        Positioned(
          right: 10,
          top: useTopAnchor ? railTop : null,
          bottom: useTopAnchor ? null : 90 + viewport.height / 10,
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: isLandscape ? 52 : 64,
                  height: isLandscape ? 52 : 64,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.topCenter,
                    children: [
                      Semantics(
                        button: true,
                        label: '查看 ${entry.authorName} 的主页',
                        excludeSemantics: true,
                        onTap: _openAuthor,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _openAuthor,
                          child: _Avatar(
                            url: entry.authorAvatar,
                            platform: entry.platform,
                            size: isLandscape ? 36 : 44,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Center(
                          child: _FollowPill(
                            followed: entry.authorFollowed,
                            busy: _followBusy,
                            onTap: _toggleFollow,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: isLandscape ? 4 : 12),
                _ReelAction(
                  icon: entry.liked ? Icons.favorite : Icons.favorite_border,
                  iconColor: entry.liked
                      ? AppColors.redAccent
                      : AppColors.white,
                  count: _formatCount(entry.likeCount),
                  onTap: _toggleLike,
                  semanticsLabel:
                      '${entry.liked ? '取消点赞' : '点赞'}，'
                      '${_formatCount(entry.likeCount)}',
                  toggled: entry.liked,
                ),
                SizedBox(height: isLandscape ? 2 : 10),
                _ReelAction(
                  icon: Icons.chat_bubble_outline,
                  count: _formatCount(entry.commentCount),
                  onTap: _openComments,
                  semanticsLabel: '评论，${_formatCount(entry.commentCount)} 条',
                ),
                if (!isLandscape) ...[
                  SizedBox(height: isLandscape ? 2 : 10),
                  ValueListenableBuilder<List<Map<String, dynamic>>>(
                    valueListenable: FavoriteStore.items,
                    builder: (context, _, __) {
                      final favorited = FavoriteStore.contains(
                        entry.platform,
                        entry.id,
                      );
                      return _ReelAction(
                        icon: favorited
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        iconColor: favorited
                            ? AppColors.warningOrange
                            : AppColors.white,
                        count: '收藏',
                        onTap: _toggleFavorite,
                        semanticsLabel: favorited ? '取消收藏' : '收藏',
                        toggled: favorited,
                      );
                    },
                  ),
                ],
                SizedBox(height: isLandscape ? 2 : 10),
                _ReelAction(
                  icon: Icons.share_outlined,
                  count: entry.shareCount > 0
                      ? _formatCount(entry.shareCount)
                      : '分享',
                  onTap: _share,
                  semanticsLabel: entry.shareCount > 0
                      ? '分享，${_formatCount(entry.shareCount)}'
                      : '分享',
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 80,
          bottom: 28,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: titleOverflow
                      ? () => setState(() => _titleExpanded = !_titleExpanded)
                      : null,
                  child: Text(
                    title,
                    maxLines: _titleExpanded ? 5 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                ),
                const SizedBox(height: 2),
                if (titleOverflow)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () =>
                        setState(() => _titleExpanded = !_titleExpanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        _titleExpanded ? '收起' : '展开',
                        style: const TextStyle(
                          color: AppColors.white70,
                          fontSize: AppTextSize.label,
                          fontWeight: FontWeight.w600,
                          shadows: [
                            Shadow(blurRadius: 4, color: AppColors.black),
                          ],
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        '@${entry.authorName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.white70,
                          fontSize: AppTextSize.bodySmall,
                          shadows: [
                            Shadow(blurRadius: 4, color: AppColors.black),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PlatformBadge(platform: entry.platform, compact: true),
                  ],
                ),
                if (topics.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    topics.map((tag) => '#$tag').join('  '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.white70,
                      fontSize: AppTextSize.label,
                      shadows: [Shadow(blurRadius: 4, color: AppColors.black)],
                    ),
                  ),
                ],
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    description,
                    maxLines: _titleExpanded ? 6 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.white70,
                      fontSize: AppTextSize.label,
                      height: 1.35,
                      shadows: [Shadow(blurRadius: 4, color: AppColors.black)],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (controller != null && controller.value.isInitialized)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 14),
              child: VideoProgressIndicator(
                controller,
                allowScrubbing: true,
                colors: const VideoProgressColors(
                  playedColor: AppColors.white,
                  bufferedColor: AppColors.white38,
                  backgroundColor: AppColors.white24,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ReelAction extends StatelessWidget {
  const _ReelAction({
    required this.icon,
    required this.count,
    this.iconColor = AppColors.white,
    this.onTap,
    this.semanticsLabel,
    this.toggled,
  });

  final IconData icon;
  final Object? count;
  final Color iconColor;
  final VoidCallback? onTap;
  final String? semanticsLabel;
  final bool? toggled;

  @override
  Widget build(BuildContext context) {
    final action = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                color: iconColor,
                size: 30,
                shadows: const [Shadow(blurRadius: 6)],
              ),
              const SizedBox(height: 2),
              Text(
                '$count',
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: AppTextSize.label,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(blurRadius: 4, color: AppColors.black)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (semanticsLabel == null) return action;
    return Semantics(
      button: true,
      label: semanticsLabel,
      toggled: toggled,
      excludeSemantics: true,
      onTap: onTap,
      child: action,
    );
  }
}

class _SearchButton extends StatelessWidget {
  const _SearchButton({
    required this.onTap,
    this.icon = Icons.search,
    this.label = '搜索',
  });

  final VoidCallback onTap;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return AppGlassIconButton(icon: icon, onTap: onTap, label: label);
  }
}

class _MixRatioSheet extends StatefulWidget {
  const _MixRatioSheet();

  @override
  State<_MixRatioSheet> createState() => _MixRatioSheetState();
}

class _MixRatioSheetState extends State<_MixRatioSheet> {
  late double _ratio;

  @override
  void initState() {
    super.initState();
    _ratio = AppSettings.mixBiliRatio.value.clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bili = (_ratio * 100).round();
    const presets = [0.4, 0.5, 0.6];
    return GlassPanel(
      margin: EdgeInsets.zero,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheetLarge),
      ),
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '综合流视频比例',
                    style: TextStyle(
                      fontSize: AppTextSize.title,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              'B站 $bili%  ·  抖音 ${100 - bili}%',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Slider(
              value: _ratio,
              min: 0,
              max: 1,
              divisions: 20,
              label: 'B站 $bili%',
              onChanged: (value) => setState(() => _ratio = value),
            ),
            const Row(
              children: [
                Text('B站', style: TextStyle(fontSize: AppTextSize.label)),
                Spacer(),
                Text('抖音', style: TextStyle(fontSize: AppTextSize.label)),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final preset in presets)
                  ChoiceChip(
                    label: Text(
                      preset == 0.5
                          ? '均衡 50/50'
                          : 'B站 ${(preset * 100).round()}%',
                    ),
                    selected: (_ratio - preset).abs() < 0.0005,
                    onSelected: (selected) {
                      if (selected) setState(() => _ratio = preset);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '仅影响「综合」视频来源；应用后会重新生成视频队列。单端内容不足时由另一端补足。',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    AppSettings.setMixBiliRatio(_ratio);
                    Navigator.of(context).pop();
                  },
                  child: const Text('应用'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class PlayerSettingsSheet extends StatelessWidget {
  const PlayerSettingsSheet({
    super.key,
    required this.speedController,
    this.onEnterCleanMode,
  });

  final PlaybackSpeedController speedController;
  final VoidCallback? onEnterCleanMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      margin: EdgeInsets.zero,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheetLarge),
      ),
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.78,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '播放设置',
                        style: TextStyle(
                          fontSize: AppTextSize.title,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, size: AppIconSize.md),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '修改后自动保存',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                _SettingsSectionLabel(label: '预取数量（向下）'),
                ValueListenableBuilder<int>(
                  valueListenable: AppSettings.preloadCount,
                  builder: (context, value, _) => Row(
                    children: [
                      IconButton(
                        tooltip: '减少预取',
                        onPressed: value <= 0
                            ? null
                            : () => AppSettings.setPreloadCount(value - 1),
                        icon: const Icon(Icons.remove_rounded),
                      ),
                      Expanded(
                        child: Text(
                          '$value 条',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '增加预取',
                        onPressed: value >= AppSettings.maxPreloadCount
                            ? null
                            : () => AppSettings.setPreloadCount(value + 1),
                        icon: const Icon(Icons.add_rounded),
                      ),
                    ],
                  ),
                ),
                _SettingsSectionLabel(label: '抖音推荐方向'),
                ValueListenableBuilder<String>(
                  valueListenable: AppSettings.douyinOrientation,
                  builder: (context, value, _) => Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final option in const [
                        ('portrait', '竖屏'),
                        ('all', '全部'),
                        ('landscape', '横屏'),
                      ])
                        ChoiceChip(
                          label: Text(option.$2),
                          selected: value == option.$1,
                          onSelected: (selected) {
                            if (selected) {
                              AppSettings.setDouyinOrientation(option.$1);
                            }
                          },
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '默认竖屏，只刷竖版抖音视频；切换后推荐/关注流会重新加载。',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: AppColors.white60),
                  ),
                ),
                _SettingsSectionLabel(label: '视频分辨率'),
                ValueListenableBuilder<String>(
                  valueListenable: AppSettings.quality,
                  builder: (context, value, _) => Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final option in const [
                        ('auto', '自动'),
                        ('1080p', '1080P'),
                        ('720p', '720P'),
                        ('480p', '480P'),
                      ])
                        ChoiceChip(
                          label: Text(option.$2),
                          selected: value == option.$1,
                          onSelected: (selected) {
                            if (selected) AppSettings.setQuality(option.$1);
                          },
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '当前视频立即重载；平台不支持的清晰度会自动降级。',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: AppColors.white60),
                  ),
                ),
                _SettingsSectionLabel(label: '播放速度'),
                ValueListenableBuilder<double>(
                  valueListenable: speedController.speed,
                  builder: (context, value, _) => Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final option in AppSettings.speedValues)
                        ChoiceChip(
                          label: Text('${option}x'),
                          selected: (value - option).abs() < 0.001,
                          onSelected: (selected) {
                            if (selected) speedController.select(option);
                          },
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<bool>(
                  valueListenable: AppSettings.autoplayNext,
                  builder: (context, value, _) => Row(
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
                              '关闭后当前视频循环播放',
                              style: TextStyle(
                                fontSize: AppTextSize.label,
                                color: AppColors.white60,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: value,
                        onChanged: AppSettings.setAutoplayNext,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<double>(
                  valueListenable: AppSettings.mixBiliRatio,
                  builder: (context, ratio, _) => Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '综合流比例',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'B站 ${(ratio * 100).round()}% · 抖音 ${((1 - ratio) * 100).round()}%',
                              style: const TextStyle(
                                fontSize: AppTextSize.label,
                                color: AppColors.white60,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => showModalBottomSheet<void>(
                          context: context,
                          backgroundColor: AppColors.transparent,
                          isScrollControlled: true,
                          useSafeArea: true,
                          builder: (_) => const _MixRatioSheet(),
                        ),
                        child: const Text('调整'),
                      ),
                    ],
                  ),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: AppSettings.guestMode,
                  builder: (context, value, _) => Row(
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
                              '推荐流使用游客身份，互动仍用当前账号',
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
                if (onEnterCleanMode != null) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: onEnterCleanMode,
                      icon: const Icon(
                        Icons.fullscreen_rounded,
                        size: AppIconSize.sm,
                      ),
                      label: const Text('进入清屏模式'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSectionLabel extends StatelessWidget {
  const _SettingsSectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Text(
        label,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _FollowPill extends StatelessWidget {
  const _FollowPill({
    required this.followed,
    required this.busy,
    required this.onTap,
  });

  final bool followed;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final action = busy ? null : onTap;
    return Semantics(
      button: true,
      label: followed ? '已关注，点击取消关注' : '关注作者',
      toggled: followed,
      excludeSemantics: true,
      onTap: action,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: action,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: AppLayout.touchTarget,
            minHeight: AppLayout.touchTarget,
          ),
          child: Center(
            child: Opacity(
              opacity: busy ? 0.5 : 1,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: followed ? AppColors.white24 : AppColors.like,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.black.withValues(alpha: 0.24),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: Text(
                  followed ? '已关注' : '关注',
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: AppTextSize.label,
                    height: 1.0,
                    fontWeight: FontWeight.w700,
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

class _Avatar extends StatelessWidget {
  const _Avatar({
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
      return CircleAvatar(
        radius: size / 2,
        child: Icon(Icons.person, size: size * 0.55),
      );
    }
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * 2).round(),
        headers: _imageHeaders(platform),
        errorBuilder: (_, _, _) => CircleAvatar(
          radius: size / 2,
          child: Icon(Icons.person, size: size * 0.55),
        ),
      ),
    );
  }
}

class _ProfileStat extends StatelessWidget {
  const _ProfileStat({required this.label, required this.value});

  final String label;
  final int? value;

  @override
  Widget build(BuildContext context) {
    final valueText = value == null ? '—' : _formatCount(value!);
    return Semantics(
      label: '$label ${value == null ? '加载中' : valueText}',
      excludeSemantics: true,
      child: RichText(
        text: TextSpan(
          children: [
            TextSpan(
              text: '$label ',
              style: const TextStyle(
                color: AppColors.white54,
                fontSize: AppTextSize.label,
              ),
            ),
            TextSpan(
              text: valueText,
              style: const TextStyle(
                color: AppColors.white,
                fontSize: AppTextSize.body,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AuthorProfilePage extends StatefulWidget {
  const AuthorProfilePage({super.key, required this.seed});

  final ReelEntry seed;

  @override
  State<AuthorProfilePage> createState() => _AuthorProfilePageState();
}

class _AuthorProfilePageState extends State<AuthorProfilePage> {
  final _videos = <ReelEntry>[];
  final _seen = <String>{};
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _followBusy = false;
  bool _followed = false;
  bool _isSelf = false;
  bool _profileLoaded = false;
  String? _error;
  String _next = '';
  late String _name;
  late String _avatar;
  String _signature = '';
  int _followerCount = 0;
  int _followingCount = 0;
  int _videoCount = 0;
  int _likedCount = 0;

  String get _platform => widget.seed.platform;

  @override
  void initState() {
    super.initState();
    _name = widget.seed.authorName;
    _avatar = widget.seed.authorAvatar;
    _followed = widget.seed.authorFollowed;
    _loadMore();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    _loadingMore = true;
    if (mounted) {
      setState(() {
        if (_videos.isEmpty) _loading = true;
        _error = null;
      });
    }
    try {
      final raw = _platform == 'douyin'
          ? await douyinAuthorJson(
              secUid: widget.seed.authorId,
              cookie: DouyinSession.isLoggedIn ? DouyinSession.cookie : '',
              cursor: _next,
              count: 18,
              quality: AppSettings.qualityQn,
            )
          : await bilibiliAuthorJson(
              mid: widget.seed.authorId,
              cookie: BilibiliSession.cookie ?? '',
              page: int.tryParse(_next) ?? 1,
              pageSize: 30,
            );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final profile =
          (decoded['profile'] as Map?)?.cast<String, dynamic>() ?? const {};
      final list = (decoded['videos'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ReelEntry.fromNormalized)
          .toList();
      final fresh = <ReelEntry>[];
      for (final entry in list) {
        if (entry.id.isEmpty) continue;
        if (_seen.add('${entry.platform}:${entry.id}')) fresh.add(entry);
      }
      final next = _text(decoded['next']);
      if (!mounted) return;
      setState(() {
        final name = _text(profile['name']);
        if (name.isNotEmpty) _name = name;
        final avatar = _normalizeUrl(_text(profile['avatar']));
        if (avatar.isNotEmpty) _avatar = avatar;
        _signature = _text(profile['signature']);
        _followerCount = _asInt(profile['follower_count']);
        _followingCount = _asInt(profile['following_count']);
        _videoCount = _asInt(profile['video_count']);
        _likedCount = _asInt(profile['liked_count']);
        _followed = profile['followed'] == true;
        _isSelf = profile['is_self'] == true;
        _profileLoaded = true;
        widget.seed.authorFollowed = _followed;
        for (final entry in fresh) {
          entry.authorFollowed = _followed;
        }
        for (final entry in _videos) {
          entry.authorFollowed = _followed;
        }
        _videos.addAll(fresh);
        _next = next;
        _hasMore = decoded['has_more'] == true && next.isNotEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _shortError(e);
        _loading = false;
      });
    } finally {
      _loadingMore = false;
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleFollow() async {
    if (_followBusy) return;
    if (_platform == 'douyin') {
      if (!DouyinSession.isLoggedIn) {
        _showMessage('请先在「我的」登录抖音');
        return;
      }
      if (!DouyinSession.hasTicketGuard) {
        _showMessage(DouyinSession.ticketGuardMissingMessage);
        return;
      }
      setState(() => _followBusy = true);
      final next = !_followed;
      try {
        final raw = await douyinFollowJson(
          secUserId: widget.seed.authorId,
          userId: widget.seed.authorUid,
          follow: next,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        if (!mounted) return;
        if (decoded['ok'] == true) {
          setState(() {
            _followed = next;
            final count = _followerCount + (next ? 1 : -1);
            _followerCount = count < 0 ? 0 : count;
            widget.seed.authorFollowed = next;
            for (final entry in _videos) {
              entry.authorFollowed = next;
            }
          });
          _showMessage(next ? '已关注' : '已取消关注');
        } else {
          _showMessage('关注失败：${decoded['message'] ?? ''}');
        }
      } catch (e) {
        _showMessage('关注失败：${_shortError(e)}');
      } finally {
        if (mounted) setState(() => _followBusy = false);
      }
      return;
    }
    final cookie = BilibiliSession.cookie;
    final csrf = BilibiliSession.csrf;
    if (cookie == null || cookie.isEmpty || csrf == null || csrf.isEmpty) {
      _showMessage('请先在「我的」登录 B站');
      return;
    }
    setState(() => _followBusy = true);
    final next = !_followed;
    try {
      final raw = await bilibiliFollowJson(
        cookie: cookie,
        csrf: csrf,
        mid: widget.seed.authorId,
        follow: next,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      if (_asInt(decoded['code']) == 0) {
        setState(() {
          _followed = next;
          final count = _followerCount + (next ? 1 : -1);
          _followerCount = count < 0 ? 0 : count;
          widget.seed.authorFollowed = next;
          for (final entry in _videos) {
            entry.authorFollowed = next;
          }
        });
        _showMessage(next ? '已关注' : '已取消关注');
      } else {
        _showMessage('关注失败：${decoded['message'] ?? decoded['code']}');
      }
    } catch (e) {
      _showMessage('关注失败：${_shortError(e)}');
    } finally {
      if (mounted) setState(() => _followBusy = false);
    }
  }

  Future<void> _openVideo(int index) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReelPagerPage(
          items: List<ReelEntry>.of(_videos),
          initialIndex: index,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      appBar: AppBar(title: const Text('个人主页')),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: GlassPanel(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: _buildHeader(),
            ),
          ),
          if (_loading && _videos.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: CircularProgressIndicator(color: AppColors.white),
              ),
            )
          else if (_error != null && _videos.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.white70),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _loadMore,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.white,
                        side: const BorderSide(color: AppColors.white38),
                      ),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            )
          else if (_videos.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text('暂无视频', style: TextStyle(color: AppColors.white54)),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.all(2),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: _platform == 'bilibili' ? 2 : 3,
                  crossAxisSpacing: 2,
                  mainAxisSpacing: 2,
                  childAspectRatio: _platform == 'bilibili' ? 1.25 : 0.72,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _ProfileVideoCard(
                    entry: _videos[index],
                    onTap: () => _openVideo(index),
                  ),
                  childCount: _videos.length,
                ),
              ),
            ),
          if (_videos.isNotEmpty) SliverToBoxAdapter(child: _buildFooter()),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Avatar(url: _avatar, platform: _platform, size: 72),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _name.isEmpty ? '作者' : _name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.white,
                              fontSize: AppTextSize.titleLarge,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (!_isSelf)
                          SizedBox(
                            height: AppLayout.touchTarget,
                            child: FilledButton(
                              onPressed: _followBusy || !_profileLoaded
                                  ? null
                                  : _toggleFollow,
                              style: FilledButton.styleFrom(
                                backgroundColor: _followed
                                    ? AppColors.white24
                                    : AppColors.like,
                                foregroundColor: AppColors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                minimumSize: const Size(
                                  0,
                                  AppLayout.touchTarget,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                textStyle: const TextStyle(
                                  fontSize: AppTextSize.label,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              child: Text(_followed ? '已关注' : '关注'),
                            ),
                          ),
                      ],
                    ),
                    if (_signature.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        _signature,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.white70,
                          fontSize: AppTextSize.label,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 20,
            runSpacing: 6,
            children: [
              _ProfileStat(
                label: '关注',
                value: _profileLoaded ? _followingCount : null,
              ),
              _ProfileStat(
                label: '粉丝',
                value: _profileLoaded ? _followerCount : null,
              ),
              _ProfileStat(
                label: '获赞',
                value: _profileLoaded ? _likedCount : null,
              ),
              _ProfileStat(
                label: '作品',
                value: _profileLoaded ? _videoCount : null,
              ),
            ],
          ),
          if (!_profileLoaded && _error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            AppInlineNotice(
              message: '作者资料加载失败',
              compact: true,
              actionLabel: '重试',
              onAction: _loadingMore ? null : _loadMore,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFooter() {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator(color: AppColors.white)),
      );
    }
    if (_error != null) {
      return Center(
        child: TextButton(onPressed: _loadMore, child: const Text('加载失败，重试')),
      );
    }
    if (_hasMore) {
      return Center(
        child: TextButton(onPressed: _loadMore, child: const Text('加载更多视频')),
      );
    }
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Center(
        child: Text('没有更多视频了', style: TextStyle(color: AppColors.white54)),
      ),
    );
  }
}

class _ProfileVideoCard extends StatelessWidget {
  const _ProfileVideoCard({required this.entry, required this.onTap});

  final ReelEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.hairline),
        child: Stack(
          fit: StackFit.expand,
          children: [
            entry.cover.isEmpty
                ? const ColoredBox(color: AppColors.mediaPlaceholder)
                : Image.network(
                    entry.cover,
                    fit: BoxFit.cover,
                    cacheWidth: 480,
                    headers: _imageHeaders(entry.platform),
                    errorBuilder: (_, _, _) =>
                        const ColoredBox(color: AppColors.mediaPlaceholder),
                  ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [AppColors.transparent, AppColors.black87],
                  stops: [0.45, 1],
                ),
              ),
            ),
            const Positioned(
              right: 5,
              top: 5,
              child: Icon(
                Icons.play_circle_fill,
                color: AppColors.white70,
                size: 18,
              ),
            ),
            Positioned(
              left: 5,
              right: 5,
              bottom: 5,
              child: Text(
                entry.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: AppTextSize.label,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inline following feed used by the Home 关注 sub-tab. It mirrors the
/// recommendation pager but has no route/back chrome; the Home channel bar
/// stays above it and owns tab switching.
class _FollowingFeedView extends StatefulWidget {
  const _FollowingFeedView({
    super.key,
    required this.items,
    required this.active,
    required this.speedController,
    required this.commentsCloseSignal,
    this.onLoadMore,
    this.onImmersiveChanged,
    this.onCommentsOpenChanged,
    this.onSearch,
    this.onOpenLogin,
    this.onOpenLive,
  });

  final List<ReelEntry> items;
  final bool active;
  final PlaybackSpeedController speedController;
  final ValueNotifier<int> commentsCloseSignal;
  final VoidCallback? onLoadMore;
  final ValueChanged<bool>? onImmersiveChanged;
  final ValueChanged<bool>? onCommentsOpenChanged;
  final Future<void> Function()? onSearch;
  final VoidCallback? onOpenLogin;
  final ValueChanged<Map<String, dynamic>>? onOpenLive;

  @override
  State<_FollowingFeedView> createState() => _FollowingFeedViewState();
}

class _FollowingFeedViewState extends State<_FollowingFeedView> {
  late final PageController _controller;
  final _DouyinPageDragState _pageDragState = _DouyinPageDragState();
  late final _DouyinPageScrollPhysics _pagePhysics = _DouyinPageScrollPhysics(
    dragState: _pageDragState,
  );
  final ValueNotifier<int> _activeIndex = ValueNotifier<int>(0);
  bool _commentsOpen = false;
  int _current = 0;
  int _preloadAhead = AppSettings.preloadCount.value;
  int get _decodeAhead =>
      _preloadAhead > 0 ? (Platform.operatingSystem == 'ohos' ? 3 : 3) : 0;

  @override
  void initState() {
    super.initState();
    _controller = PageController();
    _activeIndex.value = 0;
    AppSettings.preloadCount.addListener(_handlePreloadSettingChanged);
  }

  @override
  void dispose() {
    AppSettings.preloadCount.removeListener(_handlePreloadSettingChanged);
    _controller.dispose();
    _activeIndex.dispose();
    super.dispose();
  }

  void _handlePreloadSettingChanged() {
    final next = AppSettings.preloadCount.value;
    if (next == _preloadAhead) return;
    setState(() => _preloadAhead = next);
  }

  Future<void> _advanceToNext() async {
    if (!mounted || _commentsOpen) return;
    final next = _current + 1;
    if (next >= widget.items.length || !_controller.hasClients) return;
    await _controller.animateToPage(
      next,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _previous() {
    if (!mounted || _commentsOpen || _current <= 0 || !_controller.hasClients) {
      return;
    }
    unawaited(
      _controller.animateToPage(
        _current - 1,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _FeedHoldFallback(
      physics: _pagePhysics,
      controller: _controller,
      child: PageView.builder(
        controller: _controller,
        clipBehavior: Clip.none,
        scrollDirection: Axis.vertical,
        allowImplicitScrolling: true,
        physics: _commentsOpen || videoRenderPolicy.needsRawPageSwipes
            ? const NeverScrollableScrollPhysics()
            : _pagePhysics,
        scrollCacheExtent: ScrollCacheExtent.viewport(_preloadAhead.toDouble()),
        itemCount: widget.items.length,
        onPageChanged: (index) {
          _activeIndex.value = index;
          setState(() => _current = index);
          widget.onCommentsOpenChanged?.call(false);
          if (widget.onLoadMore != null && index >= widget.items.length - 3) {
            widget.onLoadMore!();
          }
        },
        itemBuilder: (context, index) {
          final entry = widget.items[index];
          return ValueListenableBuilder<int>(
            valueListenable: _activeIndex,
            builder: (context, activeIndex, _) {
              return ReelView(
                key: ValueKey('following:${entry.platform}:${entry.id}'),
                entry: entry,
                active: widget.active && activeIndex == index,
                preload:
                    activeIndex >= 0 &&
                    index >= activeIndex - _feedPreloadBehind(_decodeAhead) &&
                    index <= activeIndex + _decodeAhead,
                preloadSurface:
                    _decodeAhead > 0 &&
                    activeIndex >= 0 &&
                    index >= activeIndex - _feedPreloadBehind(_decodeAhead) &&
                    index <= activeIndex + _decodeAhead,
                prefetchOnly:
                    activeIndex >= 0 &&
                    index > activeIndex + _decodeAhead &&
                    index <= activeIndex + _preloadAhead,
                preloadRank: activeIndex >= 0 && index > activeIndex
                    ? index - activeIndex
                    : 999,
                speedController: widget.speedController,
                onImmersiveChanged: widget.onImmersiveChanged,
                onSearch: widget.onSearch,
                onOpenLogin: widget.onOpenLogin,
                onOpenLive: widget.onOpenLive,
                onCommentsOpenChanged: (open) {
                  if (mounted && _commentsOpen != open) {
                    setState(() => _commentsOpen = open);
                  }
                  widget.onCommentsOpenChanged?.call(open);
                },
                commentsCloseSignal: widget.commentsCloseSignal,
                onAutoNext: _advanceToNext,
                onSwipeNext: videoRenderPolicy.needsRawPageSwipes
                    ? () => unawaited(_advanceToNext())
                    : null,
                onSwipePrevious: videoRenderPolicy.needsRawPageSwipes
                    ? _previous
                    : null,
              );
            },
          );
        },
      ),
    );
  }
}

class ReelPagerPage extends StatefulWidget {
  const ReelPagerPage({
    super.key,
    required this.items,
    required this.initialIndex,
  });

  final List<ReelEntry> items;
  final int initialIndex;

  @override
  State<ReelPagerPage> createState() => _ReelPagerPageState();
}

class _ReelPagerPageState extends State<ReelPagerPage> {
  late final PageController _controller;
  final _DouyinPageDragState _pageDragState = _DouyinPageDragState();
  late final _DouyinPageScrollPhysics _pagePhysics = _DouyinPageScrollPhysics(
    dragState: _pageDragState,
  );
  final _speedController = PlaybackSpeedController();
  final ValueNotifier<int> _activeIndex = ValueNotifier<int>(0);
  final ValueNotifier<int> _closeCommentsSignal = ValueNotifier<int>(0);
  bool _immersive = false;
  bool _commentsOpen = false;
  late int _current;
  int _preloadAhead = AppSettings.preloadCount.value;
  int get _decodeAhead =>
      _preloadAhead > 0 ? (Platform.operatingSystem == 'ohos' ? 3 : 3) : 0;

  @override
  void initState() {
    super.initState();
    final last = widget.items.length - 1;
    _current = widget.initialIndex < 0
        ? 0
        : (widget.initialIndex > last ? last : widget.initialIndex);
    _controller = PageController(initialPage: _current);
    _activeIndex.value = _current;
    AppSettings.preloadCount.addListener(_handlePreloadSettingChanged);
  }

  @override
  void dispose() {
    _controller.dispose();
    _speedController.dispose();
    _activeIndex.dispose();
    _closeCommentsSignal.dispose();
    AppSettings.preloadCount.removeListener(_handlePreloadSettingChanged);
    super.dispose();
  }

  Future<void> _advanceToNext() async {
    if (!mounted || _commentsOpen) return;
    final next = _current + 1;
    if (next >= widget.items.length || !_controller.hasClients) return;
    await _controller.animateToPage(
      next,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _handlePreloadSettingChanged() {
    final next = AppSettings.preloadCount.value;
    if (next == _preloadAhead) return;
    setState(() => _preloadAhead = next);
  }

  void _handleBack() {
    if (_commentsOpen) {
      _closeCommentsSignal.value++;
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_commentsOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_commentsOpen) _closeCommentsSignal.value++;
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: AppColors.black,
          body: Stack(
            children: [
              _FeedHoldFallback(
                physics: _pagePhysics,
                controller: _controller,
                child: PageView.builder(
                  controller: _controller,
                  clipBehavior: Clip.none,
                  scrollDirection: Axis.vertical,
                  allowImplicitScrolling: true,
                  physics: _commentsOpen || videoRenderPolicy.needsRawPageSwipes
                      ? const NeverScrollableScrollPhysics()
                      : _pagePhysics,
                  scrollCacheExtent: ScrollCacheExtent.viewport(
                    _preloadAhead.toDouble(),
                  ),
                  itemCount: widget.items.length,
                  onPageChanged: (index) {
                    _activeIndex.value = index;
                    setState(() => _current = index);
                  },
                  itemBuilder: (context, index) {
                    final entry = widget.items[index];
                    return ValueListenableBuilder<int>(
                      valueListenable: _activeIndex,
                      builder: (context, activeIndex, _) {
                        return ReelView(
                          key: ValueKey('${entry.platform}:${entry.id}'),
                          entry: entry,
                          active: activeIndex == index,
                          preload:
                              activeIndex >= 0 &&
                              index != activeIndex &&
                              index >=
                                  activeIndex -
                                      _feedPreloadBehind(_decodeAhead) &&
                              index <= activeIndex + _decodeAhead,
                          preloadSurface:
                              _decodeAhead > 0 &&
                              activeIndex >= 0 &&
                              index >=
                                  activeIndex -
                                      _feedPreloadBehind(_decodeAhead) &&
                              index <= activeIndex + _decodeAhead,
                          prefetchOnly:
                              activeIndex >= 0 &&
                              index > activeIndex + _decodeAhead &&
                              index <= activeIndex + _preloadAhead,
                          preloadRank: activeIndex >= 0 && index > activeIndex
                              ? index - activeIndex
                              : 999,
                          speedController: _speedController,
                          onImmersiveChanged: (hidden) {
                            if (mounted) setState(() => _immersive = hidden);
                          },
                          onCommentsOpenChanged: (open) {
                            if (mounted) setState(() => _commentsOpen = open);
                          },
                          commentsCloseSignal: _closeCommentsSignal,
                          onAutoNext: _advanceToNext,
                          onSwipeNext: videoRenderPolicy.needsRawPageSwipes
                              ? () => unawaited(_advanceToNext())
                              : null,
                          onSwipePrevious: videoRenderPolicy.needsRawPageSwipes
                              ? () => _controller.animateToPage(
                                  (_current - 1).clamp(
                                    0,
                                    widget.items.length - 1,
                                  ),
                                  duration: const Duration(milliseconds: 240),
                                  curve: Curves.easeOutCubic,
                                )
                              : null,
                        );
                      },
                    );
                  },
                ),
              ),
              Positioned(
                left: 12,
                top: 8,
                child: SafeArea(
                  child: IgnorePointer(
                    ignoring: _immersive || _commentsOpen,
                    child: AnimatedOpacity(
                      opacity: (_immersive || _commentsOpen) ? 0 : 1,
                      duration: const Duration(milliseconds: 120),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _handleBack,
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: const BoxDecoration(
                            color: AppColors.black45,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_back,
                            color: AppColors.white,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CommentEmote {
  const CommentEmote({required this.text, required this.url, this.size = 1});

  final String text;
  final String url;
  final int size;

  factory CommentEmote.fromJson(Map<String, dynamic> json) {
    return CommentEmote(
      text: _text(json['text']),
      url: _normalizeUrl(_text(json['url'])),
      size: _asInt(json['size']) <= 0 ? 1 : _asInt(json['size']),
    );
  }
}

class CommentData {
  CommentData({
    required this.id,
    required this.text,
    required this.likeCount,
    required this.replyCount,
    required this.ctime,
    required this.userName,
    required this.userAvatar,
    required this.liked,
    this.downvoted = false,
    this.userId = '',
    this.userSecUid = '',
    this.region = '',
    this.parentId = '',
    this.rootId = '',
    this.replyToName = '',
    this.emotes = const [],
    this.pictures = const [],
  });

  final String id;
  final String text;
  int likeCount;
  int replyCount;
  final int ctime;
  final String userName;
  final String userAvatar;
  bool liked;
  bool downvoted;
  final String userId;
  final String userSecUid;
  final String region;
  final String parentId;
  final String rootId;
  final String replyToName;
  final List<CommentEmote> emotes;
  final List<String> pictures;

  factory CommentData.fromJson(Map<String, dynamic> json) {
    final rawEmotes = json['emotes'];
    final emotes = rawEmotes is List
        ? rawEmotes
              .whereType<Map<String, dynamic>>()
              .map(CommentEmote.fromJson)
              .where((emote) => emote.text.isNotEmpty && emote.url.isNotEmpty)
              .toList(growable: false)
        : const <CommentEmote>[];
    return CommentData(
      id: _text(json['id']),
      text: _text(json['text']),
      likeCount: _asInt(json['like_count']),
      replyCount: _asInt(json['reply_count']),
      ctime: _asInt(json['ctime']),
      userName: _text(json['user_name']),
      userAvatar: _normalizeUrl(_text(json['user_avatar'])),
      liked: json['liked'] == true,
      downvoted: _asInt(json['action']) == 2,
      userId: _text(json['user_id']),
      userSecUid: _text(json['user_sec_uid']),
      region: _text(json['region']),
      parentId: _text(json['parent']),
      rootId: _text(json['root']),
      replyToName: _text(json['reply_to_name']),
      emotes: emotes,
      pictures: (json['pictures'] as List? ?? const [])
          .whereType<Map>()
          .map((picture) => _text(picture['url']))
          .where((url) => url.isNotEmpty)
          .toList(growable: false),
    );
  }
}

/// Bilibili comments carry image emotes out-of-band in content.emote. Render
/// the matching tokens as inline images instead of leaking "[doge]" as text.
class BilibiliEmojiText extends StatelessWidget {
  const BilibiliEmojiText({
    super.key,
    required this.text,
    required this.emotes,
    this.style,
  });

  final String text;
  final List<CommentEmote> emotes;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    if (emotes.isEmpty || !text.contains('[')) {
      return Text(text, style: style);
    }
    final byToken = <String, CommentEmote>{
      for (final emote in emotes) emote.text: emote,
    };
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'\[[^\[\]]+\]');
    var last = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > last) {
        spans.add(TextSpan(text: text.substring(last, match.start)));
      }
      final token = match.group(0)!;
      final emote = byToken[token];
      if (emote == null) {
        spans.add(TextSpan(text: token));
      } else {
        final pixels = emote.size >= 2 ? 38.0 : 24.0;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Image.network(
                emote.url,
                width: pixels,
                height: pixels,
                fit: BoxFit.contain,
                cacheWidth: (pixels * 2).round(),
                headers: _imageHeaders('bilibili'),
                errorBuilder: (_, _, _) => Text(token, style: style),
              ),
            ),
          ),
        );
      }
      last = match.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last)));
    }
    return Text.rich(TextSpan(children: spans), style: style);
  }
}

void _openCommentAuthorProfile(
  BuildContext context,
  String platform,
  CommentData comment,
) {
  final authorId = platform == 'douyin' ? comment.userSecUid : comment.userId;
  if (authorId.isEmpty) return;
  final seed = ReelEntry(
    platform: platform,
    id: '',
    aid: 0,
    title: '',
    authorName: comment.userName,
    authorAvatar: comment.userAvatar,
    authorId: authorId,
    authorUid: comment.userId,
    authorFollowed: false,
    cover: comment.userAvatar,
    directVideoUrl: null,
    likeCount: 0,
    commentCount: 0,
    shareCount: 0,
    liked: false,
    likeStateKnown: true,
  );
  if (ModalRoute.of(context)?.isCurrent != true) return;
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => AuthorProfilePage(seed: seed)),
  );
}

class _CommentRepliesState {
  _CommentRepliesState(this.cursor);

  bool expanded = false;
  bool loaded = false;
  bool loading = false;
  bool loadingMore = false;
  bool hasMore = true;
  String cursor;
  String? error;
  final items = <CommentData>[];
  final seen = <String>{};
}

/// Douyin live cards in the video feed play the live stream in place instead of
/// showing a static cover that needs another tap. The whole card remains
/// tappable to enter the full room for chat and interaction.
class _LiveFeedCard extends StatefulWidget {
  const _LiveFeedCard({required this.entry, required this.active, this.onOpen});

  final ReelEntry entry;
  final bool active;
  final ValueChanged<Map<String, dynamic>>? onOpen;

  @override
  State<_LiveFeedCard> createState() => _LiveFeedCardState();
}

class _LiveFeedCardState extends State<_LiveFeedCard>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  bool _starting = false;
  bool _appActive = true;
  bool _pageCovered = false;
  PageRoute<dynamic>? _route;
  int _generation = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appActive = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    appPageRouteTracker.top.addListener(_handleRouteChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic>) _route = route;
    _handleRouteChanged();
    _syncPlayback();
  }

  @override
  void didUpdateWidget(covariant _LiveFeedCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.entry.id != widget.entry.id) {
      _syncPlayback();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    _syncPlayback();
  }

  @override
  void dispose() {
    _generation++;
    appPageRouteTracker.top.removeListener(_handleRouteChanged);
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(_disposeController(controller));
    super.dispose();
  }

  bool get _shouldPlay => widget.active && _appActive && !_pageCovered;

  void _handleRouteChanged() {
    final top = appPageRouteTracker.top.value;
    final covered = _route != null && top != null && !identical(top, _route);
    if (covered == _pageCovered) return;
    _pageCovered = covered;
    _syncPlayback();
  }

  Map<String, dynamic> _liveData() {
    final entry = widget.entry;
    final live = entry.liveData ?? const <String, dynamic>{};
    final data = Map<String, dynamic>.from(live);
    data['platform'] = 'douyin';
    if (_text(data['room_id']).isEmpty) data['room_id'] = entry.id;
    if (_text(data['title']).isEmpty) {
      data['title'] = entry.title.isNotEmpty ? entry.title : '抖音直播';
    }
    if (_text(data['anchor']).isEmpty) data['anchor'] = entry.authorName;
    if (_text(data['cover']).isEmpty) data['cover'] = entry.cover;
    if (_text(data['avatar']).isEmpty) data['avatar'] = entry.authorAvatar;
    return data;
  }

  String _liveUrl() {
    final urls = _liveData()['video_urls'];
    if (urls is Map) {
      for (final key in const ['HD1', 'FULL_HD1', 'SD1', 'SD2', 'LD1']) {
        final value = _text(urls[key]);
        if (value.isNotEmpty) return _normalizeUrl(value);
      }
    }
    return _normalizeUrl(_text(_liveData()['video_url']));
  }

  void _syncPlayback() {
    if (!mounted) return;
    if (_shouldPlay) {
      unawaited(_startOrResume());
    } else {
      unawaited(_stop());
    }
  }

  Future<void> _startOrResume() async {
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      if (!controller.value.isPlaying) {
        try {
          await controller.play();
        } catch (_) {}
      }
      return;
    }
    if (_starting) return;
    await _start();
  }

  Future<void> _start() async {
    if (!mounted || !_shouldPlay || _starting) return;
    _starting = true;
    final generation = ++_generation;
    final previous = _controller;
    _controller = null;
    if (previous != null) await _disposeController(previous);
    if (!mounted || generation != _generation || !_shouldPlay) {
      _starting = false;
      return;
    }
    final url = _liveUrl();
    if (url.isEmpty) {
      _starting = false;
      if (mounted) setState(() => _error = '直播间没有可用播放地址');
      return;
    }
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(url),
      viewType: liveVideoViewType,
      httpHeaders: const {
        'Referer': 'https://live.douyin.com/',
        'User-Agent': _douyinVideoUA,
      },
    );
    _controller = controller;
    if (mounted) setState(() => _error = null);
    try {
      // Live previews are optional; never leave the card on a spinner while a
      // fragmented/behind-window live stream negotiates its first frame.
      await controller.initialize().timeout(const Duration(seconds: 4));
      if (!mounted ||
          generation != _generation ||
          !_shouldPlay ||
          !identical(_controller, controller)) {
        if (identical(_controller, controller)) _controller = null;
        await _disposeController(controller);
        _starting = false;
        return;
      }
      await controller.play();
      if (!mounted ||
          generation != _generation ||
          !_shouldPlay ||
          !identical(_controller, controller)) {
        if (identical(_controller, controller)) _controller = null;
        await _disposeController(controller);
        _starting = false;
        return;
      }
      _starting = false;
      if (mounted) setState(() {});
    } catch (_) {
      if (identical(_controller, controller)) _controller = null;
      await _disposeController(controller);
      _starting = false;
      if (mounted && generation == _generation) {
        setState(() => _error = '直播加载失败，可点击进入直播间');
      }
    }
  }

  Future<void> _stop() async {
    _generation++;
    _starting = false;
    final controller = _controller;
    _controller = null;
    if (controller != null) await _disposeController(controller);
    if (mounted && _error != null) setState(() => _error = null);
  }

  Future<void> _disposeController(VideoPlayerController controller) async {
    try {
      await controller.pause();
    } catch (_) {}
    try {
      await controller.dispose();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final data = _liveData();
    final title = _text(data['title']);
    final anchor = _text(data['anchor']);
    final cover = _text(data['cover']);
    final online = _asInt(data['online']);
    final onlineText = online >= 10000
        ? '${(online / 10000).toStringAsFixed(1)}万'
        : '$online';
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    final aspect = ready && controller.value.aspectRatio > 0
        ? controller.value.aspectRatio
        : 9 / 16;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onOpen?.call(data),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (cover.isNotEmpty)
            Image.network(
              cover,
              fit: BoxFit.cover,
              cacheWidth: 1080,
              headers: _imageHeaders('douyin'),
              errorBuilder: (_, _, _) =>
                  const ColoredBox(color: AppColors.black),
            )
          else
            const ColoredBox(color: AppColors.black),
          if (ready)
            Center(
              child: AspectRatio(
                aspectRatio: aspect,
                child: VideoPlayer(controller),
              ),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x44000000),
                  Color(0x00000000),
                  Color(0xCC000000),
                ],
              ),
            ),
          ),
          if (!ready && cover.isEmpty)
            Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.white70,
                          fontSize: AppTextSize.bodySmall,
                        ),
                      ),
                    )
                  : const SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: AppColors.white,
                      ),
                    ),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.like,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.live_tv_rounded,
                          color: AppColors.white,
                          size: 15,
                        ),
                        SizedBox(width: 4),
                        Text(
                          '直播中',
                          style: TextStyle(
                            color: AppColors.white,
                            fontSize: AppTextSize.label,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.only(right: 100),
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.white,
                        fontSize: AppTextSize.title,
                        fontWeight: FontWeight.w800,
                        height: 1.3,
                        shadows: [
                          Shadow(blurRadius: 8, color: AppColors.black),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${anchor.isEmpty ? '抖音主播' : '@$anchor'} · $onlineText 人在看',
                    style: const TextStyle(
                      color: AppColors.white70,
                      fontSize: AppTextSize.bodySmall,
                      shadows: [Shadow(blurRadius: 4, color: AppColors.black)],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 16,
            bottom: 30,
            child: SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(
                    color: AppColors.white.withValues(alpha: 0.25),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '进入直播间',
                      style: TextStyle(
                        color: AppColors.white,
                        fontSize: AppTextSize.label,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(width: 3),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.white,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CommentsSheet extends StatefulWidget {
  const CommentsSheet({
    super.key,
    required this.item,
    this.onClose,
    this.onOpenLogin,
    this.onToggleExpand,
    this.expanded = false,
  });

  final ReelEntry item;
  final VoidCallback? onClose;
  final VoidCallback? onOpenLogin;
  final VoidCallback? onToggleExpand;
  final bool expanded;

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final _input = TextEditingController();
  final _composerFocus = FocusNode();
  final _scrollController = ScrollController();
  final _items = <CommentData>[];
  final _seen = <String>{};
  final _replies = <String, _CommentRepliesState>{};
  final _commentActionBusy = <String>{};
  XFile? _image;
  CommentData? _replyRoot;
  CommentData? _replyParent;
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  bool _hasMore = true;
  String? _error;
  String? _notice;
  late String _cursor;
  late int _total;

  @override
  void initState() {
    super.initState();
    _cursor = widget.item.isDouyin ? '0' : '1';
    _total = widget.item.commentCount;
    _scrollController.addListener(_handleCommentsScroll);
    final cached = CommentPrefetch.instance.peek(
      platform: widget.item.platform,
      id: widget.item.id,
    );
    if (cached != null) {
      debugPrint(
        '[comments] sheet cache hit ${widget.item.platform}:${widget.item.id} total=${cached.total}',
      );
      _applyFirstPage(cached);
    } else {
      unawaited(_loadInitialComments());
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleCommentsScroll);
    _scrollController.dispose();
    _input.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  void _applyFirstPage(CommentFirstPage page) {
    for (final comment in page.items.map(CommentData.fromJson)) {
      if (comment.id.isNotEmpty && _seen.add(comment.id)) {
        _items.add(comment);
      }
    }
    _cursor = page.next;
    _hasMore = page.hasMore;
    _loading = false;
    _error = null;
    if (page.total > 0) {
      _total = page.total;
      widget.item.commentCount = page.total;
    }
  }

  Future<void> _loadInitialComments() async {
    if (_loadingMore) return;
    _loadingMore = true;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final page = await CommentPrefetch.instance.ensure(
        platform: widget.item.platform,
        id: widget.item.id,
        aid: widget.item.aid,
      );
      if (!mounted) return;
      setState(() {
        _applyFirstPage(page);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _shortError(e);
        _loading = false;
      });
    } finally {
      _loadingMore = false;
      if (mounted) {
        setState(() {});
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _handleCommentsScroll(),
        );
      }
    }
  }

  void _handleCommentsScroll() {
    if (!mounted || _loading || _loadingMore || !_hasMore) return;
    if (!_scrollController.hasClients) return;
    // Keep roughly five comment tiles ready below the viewport; the next API
    // page is requested before the footer reaches the screen.
    if (_scrollController.position.extentAfter <= 5 * 110) {
      unawaited(_loadMore());
    }
  }

  bool get _canSend => widget.item.isDouyin
      ? DouyinSession.isLoggedIn && DouyinSession.hasTicketGuard
      : BilibiliSession.isLoggedIn && BilibiliSession.canWrite;

  String get _hint {
    if (widget.item.isDouyin) {
      if (!DouyinSession.isLoggedIn) return '登录抖音后可发评论';
      if (!DouyinSession.hasTicketGuard) return '抖音登录不完整，请重新登录';
      return '善语结善缘，友善发言…';
    }
    if (!BilibiliSession.isLoggedIn) return '登录 B站后可发评论';
    if (!BilibiliSession.canWrite) {
      return 'B站登录不完整，请重新登录';
    }
    return '善语结善缘，友善发言…';
  }

  _CommentRepliesState _replyState(CommentData root) {
    return _replies.putIfAbsent(
      root.id,
      () => _CommentRepliesState(widget.item.isDouyin ? '0' : '1'),
    );
  }

  bool get _canReactComment =>
      !widget.item.isDouyin &&
      BilibiliSession.isLoggedIn &&
      BilibiliSession.canWrite;

  bool get _canLikeComment =>
      widget.item.isDouyin ? DouyinSession.isLoggedIn : _canReactComment;

  bool get _canDislikeComment => !widget.item.isDouyin && _canReactComment;

  Future<void> _toggleDouyinCommentLike(CommentData comment) async {
    if (_commentActionBusy.contains(comment.id)) return;
    if (!DouyinSession.isLoggedIn) {
      setState(() => _notice = '请先在「我的」登录抖音');
      return;
    }
    final target = !comment.liked;
    setState(() => _commentActionBusy.add(comment.id));
    try {
      final raw = await douyinCommentDiggJson(
        awemeId: widget.item.id,
        commentId: comment.id,
        like: target,
      );
      if (!mounted) return;
      final result = jsonDecode(raw) as Map<String, dynamic>;
      if (result['ok'] != true) {
        setState(
          () => _notice = '点赞失败：${result['message'] ?? result['code'] ?? ''}',
        );
        return;
      }
      setState(() {
        comment.liked = target;
        if (target) {
          comment.likeCount += 1;
        } else if (comment.likeCount > 0) {
          comment.likeCount -= 1;
        }
        _notice = null;
      });
      CommentPrefetch.instance.invalidate(
        platform: widget.item.platform,
        id: widget.item.id,
      );
    } catch (e) {
      if (mounted) setState(() => _notice = _shortError(e));
    } finally {
      if (mounted) {
        setState(() => _commentActionBusy.remove(comment.id));
      } else {
        _commentActionBusy.remove(comment.id);
      }
    }
  }

  Future<void> _toggleCommentLike(CommentData comment) async {
    if (_commentActionBusy.contains(comment.id)) return;
    if (widget.item.isDouyin) {
      await _toggleDouyinCommentLike(comment);
      return;
    }
    final cookie = BilibiliSession.cookie;
    final csrf = BilibiliSession.csrf;
    if (cookie == null || csrf == null) {
      setState(() => _notice = '请先登录 B站');
      return;
    }
    final target = !comment.liked;
    setState(() => _commentActionBusy.add(comment.id));
    try {
      final result = await bilibiliCommentLike(
        cookie: cookie,
        csrf: csrf,
        aid: widget.item.aid,
        rpid: comment.id,
        like: target,
      );
      if (!mounted) return;
      final code = _asInt(result['code']);
      if (code != 0) {
        setState(() => _notice = '点赞失败：${result['message'] ?? code}');
        return;
      }
      setState(() {
        if (target) {
          comment.liked = true;
          comment.downvoted = false;
          comment.likeCount += 1;
        } else {
          comment.liked = false;
          if (comment.likeCount > 0) comment.likeCount -= 1;
        }
        _notice = null;
      });
      CommentPrefetch.instance.invalidate(
        platform: widget.item.platform,
        id: widget.item.id,
      );
    } catch (e) {
      if (mounted) setState(() => _notice = '点赞失败：${_shortError(e)}');
    } finally {
      if (mounted) {
        setState(() => _commentActionBusy.remove(comment.id));
      } else {
        _commentActionBusy.remove(comment.id);
      }
    }
  }

  Future<void> _toggleCommentHate(CommentData comment) async {
    if (_commentActionBusy.contains(comment.id)) return;
    final cookie = BilibiliSession.cookie;
    final csrf = BilibiliSession.csrf;
    if (cookie == null || csrf == null) {
      setState(() => _notice = '请先登录 B站');
      return;
    }
    final target = !comment.downvoted;
    setState(() => _commentActionBusy.add(comment.id));
    try {
      final result = await bilibiliCommentHate(
        cookie: cookie,
        csrf: csrf,
        aid: widget.item.aid,
        rpid: comment.id,
        hate: target,
      );
      if (!mounted) return;
      final code = _asInt(result['code']);
      if (code != 0) {
        setState(() => _notice = '点踩失败：${result['message'] ?? code}');
        return;
      }
      setState(() {
        if (target) {
          if (comment.liked) {
            comment.liked = false;
            if (comment.likeCount > 0) comment.likeCount -= 1;
          }
          comment.downvoted = true;
        } else {
          comment.downvoted = false;
        }
        _notice = null;
      });
      CommentPrefetch.instance.invalidate(
        platform: widget.item.platform,
        id: widget.item.id,
      );
    } catch (e) {
      if (mounted) setState(() => _notice = '点踩失败：${_shortError(e)}');
    } finally {
      if (mounted) {
        setState(() => _commentActionBusy.remove(comment.id));
      } else {
        _commentActionBusy.remove(comment.id);
      }
    }
  }

  Future<void> _verifyCommentVisibility(String rpid) async {
    await Future<void>.delayed(const Duration(seconds: 8));
    if (!mounted) return;
    final visible = await bilibiliCommentVisibleToGuests(
      aid: widget.item.aid,
      rpid: rpid,
      cookie: BilibiliSession.cookie,
    );
    if (!mounted || visible != false) return;
    setState(() {
      _notice = '评论已提交，但暂未在公开列表看到，可能正在审核或仅自己可见';
    });
  }

  Future<void> _toggleReplies(CommentData root) async {
    final state = _replyState(root);
    if (state.expanded) {
      setState(() => state.expanded = false);
      return;
    }
    setState(() => state.expanded = true);
    if (!state.loaded && !state.loading) {
      await _loadReplies(root, state, more: false);
    }
  }

  Future<void> _loadReplies(
    CommentData root,
    _CommentRepliesState state, {
    required bool more,
  }) async {
    if (state.loading || (more && state.loadingMore)) return;
    if (more && !state.hasMore) return;
    setState(() {
      if (more) {
        state.loadingMore = true;
      } else {
        state.loading = true;
      }
      state.error = null;
    });
    try {
      final raw = widget.item.isDouyin
          ? await douyinRepliesPageJson(
              cookie: '',
              awemeId: widget.item.id,
              commentId: root.id,
              cursor: state.cursor,
              count: 10,
            )
          : await bilibiliCommentRepliesJson(
              cookie: BilibiliSession.cookie ?? '',
              aid: widget.item.aid,
              root: root.id,
              page: int.tryParse(state.cursor) ?? 1,
              pageSize: 10,
            );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = (decoded['items'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(CommentData.fromJson)
          .toList();
      final total = _asInt(decoded['total']);
      final next = _text(decoded['next']);
      if (!mounted) return;
      setState(() {
        for (final reply in list) {
          if (reply.id.isNotEmpty && state.seen.add(reply.id)) {
            state.items.add(reply);
          }
        }
        state.cursor = next;
        state.hasMore = decoded['has_more'] == true && next.isNotEmpty;
        state.loaded = true;
        state.loading = false;
        state.loadingMore = false;
        if (total > 0) root.replyCount = total;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        state.error = _shortError(e);
        state.loading = false;
        state.loadingMore = false;
      });
    }
  }

  Future<void> _startReply(CommentData root, CommentData target) async {
    if (_image != null) {
      setState(() => _notice = '带图评论仅支持主评论，请先移除图片再回复');
      return;
    }
    final state = _replyState(root);
    if (!state.expanded) {
      setState(() => state.expanded = true);
    }
    if (!state.loaded && !state.loading) {
      await _loadReplies(root, state, more: false);
    }
    if (!mounted) return;
    setState(() {
      _replyRoot = root;
      _replyParent = target;
    });
    _composerFocus.requestFocus();
  }

  void _cancelReply() {
    setState(() {
      _replyRoot = null;
      _replyParent = null;
    });
  }

  void _applyPublishedComment(CommentData? reply) {
    final root = _replyRoot;
    if (root == null) {
      if (reply != null && reply.id.isNotEmpty && _seen.add(reply.id)) {
        _items.insert(0, reply);
      }
    } else {
      final state = _replyState(root);
      state.expanded = true;
      state.loaded = true;
      if (reply != null && reply.id.isNotEmpty && state.seen.add(reply.id)) {
        state.items.insert(0, reply);
      }
      root.replyCount += 1;
    }
    _total += 1;
    widget.item.commentCount = _total;
    CommentPrefetch.instance.invalidate(
      platform: widget.item.platform,
      id: widget.item.id,
    );
    _replyRoot = null;
    _replyParent = null;
    _notice = null;
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    if (_items.isEmpty) {
      await _loadInitialComments();
      return;
    }
    _loadingMore = true;
    if (mounted) {
      setState(() {
        if (_items.isEmpty) _loading = true;
        _error = null;
      });
    }
    try {
      var decoded = <String, dynamic>{};
      var list = <CommentData>[];
      if (widget.item.isDouyin) {
        var raw = await douyinCommentsPageJson(
          cookie: '',
          awemeId: widget.item.id,
          cursor: _cursor,
          count: 10,
        );
        decoded = jsonDecode(raw) as Map<String, dynamic>;
        list = (decoded['items'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(CommentData.fromJson)
            .toList();
        final suspicious =
            list.length <= 1 &&
            (_asInt(decoded['total']) > 1 || _items.isEmpty);
        if (suspicious) {
          // The Douyin endpoint occasionally answers a valid first page with
          // a single comment while reporting more. Retry once with a smaller
          // page size before accepting the partial result.
          final retryRaw = await douyinCommentsPageJson(
            cookie: '',
            awemeId: widget.item.id,
            cursor: _cursor,
            count: 10,
          );
          final retryDecoded = jsonDecode(retryRaw) as Map<String, dynamic>;
          final retryList = (retryDecoded['items'] as List? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(CommentData.fromJson)
              .toList();
          if (retryList.length > list.length) {
            raw = retryRaw;
            decoded = retryDecoded;
            list = retryList;
          }
        }
      } else {
        final raw = await bilibiliCommentsJson(
          cookie: BilibiliSession.cookie ?? '',
          aid: widget.item.aid,
          page: int.tryParse(_cursor) ?? 1,
          pageSize: 10,
        );
        decoded = jsonDecode(raw) as Map<String, dynamic>;
        list = (decoded['items'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(CommentData.fromJson)
            .toList();
      }
      final fresh = <CommentData>[];
      for (final comment in list) {
        if (_seen.add(comment.id)) fresh.add(comment);
      }
      final total = _asInt(decoded['total']);
      final next = _text(decoded['next']);
      if (!mounted) return;
      setState(() {
        _items.addAll(fresh);
        _cursor = next;
        _hasMore = decoded['has_more'] == true && next.isNotEmpty;
        _loading = false;
        if (total > 0) {
          _total = total;
          widget.item.commentCount = _total;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _shortError(e));
    } finally {
      _loadingMore = false;
      if (mounted) {
        setState(() => _loading = false);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _handleCommentsScroll(),
        );
      }
    }
  }

  void _reloadComments() {
    if (_loadingMore) return;
    CommentPrefetch.instance.invalidate(
      platform: widget.item.platform,
      id: widget.item.id,
    );
    setState(() {
      _items.clear();
      _seen.clear();
      _replies.clear();
      _cursor = widget.item.isDouyin ? '0' : '1';
      _hasMore = true;
      _loading = true;
      _error = null;
      _total = widget.item.commentCount;
    });
    unawaited(_loadInitialComments());
  }

  Future<void> _pickImage() async {
    if (!_canReactComment || widget.item.isDouyin || _replyRoot != null) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 88,
      );
      if (!mounted || picked == null) return;
      setState(() {
        _image = picked;
        _notice = null;
      });
    } catch (e) {
      if (mounted) setState(() => _notice = '选择图片失败：${_shortError(e)}');
    }
  }

  Future<void> _send() async {
    if (_sending || !_canSend) return;
    final text = _input.text.trim();
    final image = _image;
    if (text.isEmpty) {
      if (image != null) {
        setState(() => _notice = '图片评论需要填写文字');
      }
      return;
    }
    final replyRoot = _replyRoot;
    final replyParent = _replyParent;
    if (widget.item.isDouyin) {
      setState(() => _sending = true);
      try {
        final raw = await douyinCommentPublishJson(
          awemeId: widget.item.id,
          text: text,
          replyId: replyRoot?.id ?? '',
          replyToReplyId:
              replyRoot != null &&
                  replyParent != null &&
                  replyParent.id != replyRoot.id
              ? replyParent.id
              : '',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        if (!mounted) return;
        final code = _asInt(decoded['code']);
        if (code == 0) {
          _input.clear();
          FocusScope.of(context).unfocus();
          final rawComment = decoded['comment'];
          setState(() {
            _applyPublishedComment(
              rawComment is Map<String, dynamic>
                  ? CommentData.fromJson(rawComment)
                  : null,
            );
            _notice = null;
          });
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(replyRoot == null ? '评论已发布' : '回复已发布'),
                duration: const Duration(seconds: 1),
              ),
            );
          }
        } else {
          setState(() => _notice = '发送失败：${decoded['message'] ?? code}');
        }
      } catch (e) {
        if (mounted) setState(() => _notice = '发送失败：${_shortError(e)}');
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      return;
    }
    final cookie = BilibiliSession.cookie;
    final csrf = BilibiliSession.csrf;
    if (cookie == null || csrf == null) {
      setState(() => _notice = '请先登录 B站');
      return;
    }
    setState(() => _sending = true);
    try {
      var pictures = '';
      if (image != null) {
        try {
          final bytes = await image.readAsBytes();
          final uploaded = await uploadBilibiliCommentImage(
            cookie: cookie,
            csrf: csrf,
            bytes: bytes,
            filename: image.name,
          );
          pictures = jsonEncode([
            {
              'img_src': uploaded.url,
              'img_width': uploaded.width,
              'img_height': uploaded.height,
              'img_size': uploaded.size,
            },
          ]);
        } catch (e) {
          if (mounted) {
            setState(() => _notice = '图片上传失败：${_shortError(e)}');
          }
          return;
        }
      }
      final raw = await bilibiliCommentAddJson(
        cookie: cookie,
        csrf: csrf,
        aid: widget.item.aid,
        message: text,
        root: replyRoot?.id ?? '',
        parent: replyParent?.id ?? '',
        pictures: pictures,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      final code = _asInt(decoded['code']);
      if (code == 0) {
        _input.clear();
        FocusScope.of(context).unfocus();
        final rawComment = decoded['comment'];
        setState(() {
          _image = null;
          _applyPublishedComment(
            rawComment is Map<String, dynamic>
                ? CommentData.fromJson(rawComment)
                : null,
          );
        });
        final rpid = rawComment is Map<String, dynamic>
            ? _text(rawComment['id'])
            : '';
        if (rpid.isNotEmpty && replyRoot == null) {
          unawaited(_verifyCommentVisibility(rpid));
        }
      } else {
        setState(() => _notice = '发送失败：${decoded['message'] ?? code}');
      }
    } catch (e) {
      if (mounted) setState(() => _notice = '发送失败：${_shortError(e)}');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _buildNotice() {
    final notice = _notice;
    if (notice == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        notice,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onErrorContainer,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildCommentsHeader(context),
        Expanded(child: _buildList()),
        _buildNotice(),
        _buildComposer(),
      ],
    );
  }

  Widget _buildCommentsHeader(BuildContext context) {
    final theme = Theme.of(context);
    final query = _commentSearchQuery(widget.item);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: query.isEmpty
                    ? const SizedBox.shrink()
                    : InkWell(
                        onTap: () {
                          if (ModalRoute.of(context)?.isCurrent != true) return;
                          Navigator.of(context)
                              .pushNamed('/search', arguments: query);
                        },
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Text(
                                '大家都在搜：',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              Flexible(
                                child: Text(
                                  query,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.search_rounded,
                                size: AppIconSize.xs,
                                color: theme.colorScheme.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
              if (widget.onToggleExpand != null)
                _CommentHeaderButton(
                  icon: widget.expanded
                      ? Icons.close_fullscreen_rounded
                      : Icons.open_in_full_rounded,
                  label: widget.expanded ? '收起评论区' : '展开评论区',
                  onTap: widget.onToggleExpand!,
                ),
              if (widget.onToggleExpand != null) const SizedBox(width: 2),
              _CommentHeaderButton(
                icon: Icons.close_rounded,
                label: '关闭评论区',
                onTap: widget.onClose ?? () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Center(
            child: Text(
              '${_formatCount(_total)}条评论',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildList() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      if (_error != null) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _loadInitialComments,
                child: const Text('重试'),
              ),
            ],
          ),
        );
      }
      return const Center(child: Text('暂无评论'));
    }
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(vertical: 4),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      cacheExtent: 5 * 110,
      itemCount: _items.length + 1,
      itemBuilder: (context, index) {
        if (index == _items.length) return _buildFooter();
        final comment = _items[index];
        final state = _replies[comment.id];
        final expanded = state?.expanded ?? false;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CommentTile(
              comment: comment,
              platform: widget.item.platform,
              isAuthor: _isVideoAuthor(widget.item, comment),
              onViewReplies: comment.replyCount > 0 && !expanded
                  ? () => _toggleReplies(comment)
                  : null,
              repliesExpanded: expanded,
              onReply: () => _startReply(comment, comment),
              onLike: _canLikeComment
                  ? () => _toggleCommentLike(comment)
                  : null,
              onDislike: _canDislikeComment
                  ? () => _toggleCommentHate(comment)
                  : null,
              actionBusy: _commentActionBusy.contains(comment.id),
              onAvatarTap: () => _openCommentAuthorProfile(
                context,
                widget.item.platform,
                comment,
              ),
            ),
            if (expanded && state != null) ...[
              _buildInlineReplies(comment, state),
              Padding(
                padding: const EdgeInsets.only(left: 64),
                child: _CommentRepliesExpander(
                  label: '收起',
                  expanded: true,
                  onTap: () => _toggleReplies(comment),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildInlineReplies(CommentData root, _CommentRepliesState state) {
    return Padding(
      padding: const EdgeInsets.only(left: 44, bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state.loading && state.items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          if (state.error != null && state.items.isEmpty)
            Row(
              children: [
                Text(
                  state.error!,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                TextButton(
                  onPressed: () => _loadReplies(root, state, more: false),
                  child: const Text('重试'),
                ),
              ],
            ),
          for (final reply in state.items)
            _CommentTile(
              comment: reply,
              platform: widget.item.platform,
              isAuthor: _isVideoAuthor(widget.item, reply),
              compact: true,
              replyToName: commentReplyTargetName(root, reply, state.items),
              onReply: () => _startReply(root, reply),
              onLike: _canLikeComment ? () => _toggleCommentLike(reply) : null,
              onDislike: _canDislikeComment
                  ? () => _toggleCommentHate(reply)
                  : null,
              actionBusy: _commentActionBusy.contains(reply.id),
              onAvatarTap: () => _openCommentAuthorProfile(
                context,
                widget.item.platform,
                reply,
              ),
            ),
          if (state.loadingMore)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          if (state.hasMore && !state.loading)
            TextButton(
              onPressed: () => _loadReplies(root, state, more: true),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('加载更多回复'),
            ),
          if (state.error != null && state.items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                state.error!,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFooter() {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Center(
        child: TextButton(onPressed: _loadMore, child: const Text('加载失败，重试')),
      );
    }
    if (_hasMore) {
      return Center(
        child: TextButton(onPressed: _loadMore, child: const Text('加载更多评论')),
      );
    }
    if (widget.item.isDouyin && _total > _items.length) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              '抖音仅返回 ${_items.length} 条可见评论（显示共计 $_total 条），可能部分评论已过滤。',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall,
            ),
            TextButton(onPressed: _reloadComments, child: const Text('重新加载')),
          ],
        ),
      );
    }
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Center(child: Text('没有更多评论了')),
    );
  }

  Widget _buildComposer() {
    final root = _replyRoot;
    final target = _replyParent ?? root;
    final hint = !_canSend
        ? _hint
        : root == null
        ? _hint
        : '回复 @${target?.userName ?? root.userName}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (root != null)
          Container(
            width: double.infinity,
            color: AppColors.white.withValues(alpha: 0.05),
            padding: const EdgeInsets.fromLTRB(16, 4, 6, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '回复 @${target?.userName ?? root.userName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                IconButton(
                  tooltip: '取消回复',
                  visualDensity: VisualDensity.compact,
                  onPressed: _cancelReply,
                  icon: const Icon(Icons.close, size: AppIconSize.xs),
                ),
              ],
            ),
          ),
        if (_image != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Image.file(
                    File(_image!.path),
                    width: 64,
                    height: 64,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: 64,
                      height: 64,
                      color: AppColors.white12,
                      child: const Icon(
                        Icons.image_not_supported_outlined,
                        color: AppColors.white70,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _image!.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                IconButton(
                  tooltip: '移除图片',
                  onPressed: _sending
                      ? null
                      : () => setState(() => _image = null),
                  icon: const Icon(
                    Icons.close,
                    size: AppIconSize.sm,
                    color: AppColors.white70,
                  ),
                ),
              ],
            ),
          ),
        _glassCommentComposer(
          context: context,
          controller: _input,
          hint: hint,
          canSend: _canSend,
          sending: _sending,
          onSend: _send,
          onPickImage: _canReactComment && root == null ? _pickImage : null,
          focusNode: _composerFocus,
          isDouyin: widget.item.isDouyin,
          mentions: {
            if (widget.item.authorName.trim().isNotEmpty)
              widget.item.authorName.trim(),
            for (final item in _items)
              if (item.userName.trim().isNotEmpty) item.userName.trim(),
          }.toList(),
          onLogin: widget.onOpenLogin == null
              ? null
              : () {
                  widget.onClose?.call();
                  widget.onOpenLogin?.call();
                },
        ),
      ],
    );
  }
}

class RepliesSheet extends StatefulWidget {
  const RepliesSheet({super.key, required this.item, required this.root});

  final ReelEntry item;
  final CommentData root;

  @override
  State<RepliesSheet> createState() => _RepliesSheetState();
}

class _RepliesSheetState extends State<RepliesSheet> {
  final _input = TextEditingController();
  final _scrollController = ScrollController();
  final _items = <CommentData>[];
  final _seen = <String>{};
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  bool _hasMore = true;
  String? _error;
  String? _notice;
  late String _cursor;

  @override
  void initState() {
    super.initState();
    _cursor = widget.item.isDouyin ? '0' : '1';
    _scrollController.addListener(_handleRepliesScroll);
    unawaited(_loadMore());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleRepliesScroll);
    _scrollController.dispose();
    _input.dispose();
    super.dispose();
  }

  void _handleRepliesScroll() {
    if (!mounted || _loading || _loadingMore || !_hasMore) return;
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter <= 5 * 110) {
      unawaited(_loadMore());
    }
  }

  bool get _canSend => widget.item.isDouyin
      ? DouyinSession.isLoggedIn && DouyinSession.hasTicketGuard
      : BilibiliSession.isLoggedIn && BilibiliSession.canWrite;

  String get _hint {
    if (widget.item.isDouyin) {
      if (!DouyinSession.isLoggedIn) return '登录抖音后可回复';
      if (!DouyinSession.hasTicketGuard)
        return '抖音登录态不完整（缺少 TicketGuard 证书），请到「我的」用手机号或扫码重新登录抖音';
      return '回复 ${widget.root.userName}';
    }
    if (!BilibiliSession.isLoggedIn) return '登录 B站后可回复';
    if (!BilibiliSession.canWrite) {
      return 'B站登录态不完整（缺少 csrf 凭据），请到「我的」重新登录 B站';
    }
    return '回复 ${widget.root.userName}';
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    _loadingMore = true;
    if (mounted) {
      setState(() {
        if (_items.isEmpty) _loading = true;
        _error = null;
      });
    }
    try {
      final raw = widget.item.isDouyin
          ? await douyinRepliesPageJson(
              cookie: '',
              awemeId: widget.item.id,
              commentId: widget.root.id,
              cursor: _cursor,
              count: 10,
            )
          : await bilibiliCommentRepliesJson(
              cookie: BilibiliSession.cookie ?? '',
              aid: widget.item.aid,
              root: widget.root.id,
              page: int.tryParse(_cursor) ?? 1,
              pageSize: 10,
            );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = (decoded['items'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(CommentData.fromJson)
          .toList();
      final fresh = <CommentData>[];
      for (final comment in list) {
        if (_seen.add(comment.id)) fresh.add(comment);
      }
      final total = _asInt(decoded['total']);
      final next = _text(decoded['next']);
      if (!mounted) return;
      setState(() {
        _items.addAll(fresh);
        _cursor = next;
        _hasMore = decoded['has_more'] == true && next.isNotEmpty;
        _loading = false;
        if (total > 0) widget.root.replyCount = total;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _shortError(e));
    } finally {
      _loadingMore = false;
      if (mounted) {
        setState(() => _loading = false);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _handleRepliesScroll(),
        );
      }
    }
  }

  Future<void> _send() async {
    if (_sending || !_canSend) return;
    final text = _input.text.trim();
    if (text.isEmpty) return;
    if (widget.item.isDouyin) {
      setState(() => _sending = true);
      try {
        final raw = await douyinCommentPublishJson(
          awemeId: widget.item.id,
          text: text,
          replyId: widget.root.id,
          replyToReplyId: '',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final code = _asInt(decoded['code']);
        if (code == 0) {
          _input.clear();
          FocusScope.of(context).unfocus();
          final rawComment = decoded['comment'];
          setState(() {
            if (rawComment is Map<String, dynamic>) {
              final comment = CommentData.fromJson(rawComment);
              if (comment.id.isNotEmpty && _seen.add(comment.id)) {
                _items.insert(0, comment);
              }
            }
            widget.root.replyCount += 1;
            widget.item.commentCount += 1;
            _notice = null;
          });
        } else {
          setState(() => _notice = '发送失败：${decoded['message'] ?? code}');
        }
      } catch (e) {
        if (mounted) setState(() => _notice = '发送失败：${_shortError(e)}');
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      return;
    }
    final cookie = BilibiliSession.cookie;
    final csrf = BilibiliSession.csrf;
    if (cookie == null || csrf == null) {
      setState(() => _notice = '请先登录 B站');
      return;
    }
    setState(() => _sending = true);
    try {
      final raw = await bilibiliCommentAddJson(
        cookie: cookie,
        csrf: csrf,
        aid: widget.item.aid,
        message: text,
        root: widget.root.id,
        parent: widget.root.id,
        pictures: '',
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final code = _asInt(decoded['code']);
      if (code == 0) {
        _input.clear();
        FocusScope.of(context).unfocus();
        final rawComment = decoded['comment'];
        setState(() {
          if (rawComment is Map<String, dynamic>) {
            final comment = CommentData.fromJson(rawComment);
            if (comment.id.isNotEmpty && _seen.add(comment.id)) {
              _items.insert(0, comment);
            }
          }
          widget.root.replyCount += 1;
          widget.item.commentCount += 1;
        });
        _notice = null;
      } else {
        setState(() => _notice = '发送失败：${decoded['message'] ?? code}');
      }
    } catch (e) {
      if (mounted) setState(() => _notice = '发送失败：${_shortError(e)}');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _buildNotice() {
    final notice = _notice;
    if (notice == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        notice,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onErrorContainer,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _SheetHeader(
          title: widget.root.replyCount > 0
              ? '回复 ${_formatCount(widget.root.replyCount)}'
              : '回复',
        ),
        const Divider(height: 1),
        Container(
          width: double.infinity,
          color: AppColors.white.withValues(alpha: 0.05),
          padding: const EdgeInsets.only(bottom: 4),
          child: _CommentTile(
            comment: widget.root,
            platform: widget.item.platform,
            isAuthor: _isVideoAuthor(widget.item, widget.root),
            onAvatarTap: () => _openCommentAuthorProfile(
              context,
              widget.item.platform,
              widget.root,
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _buildList()),
        _buildNotice(),
        _buildComposer(),
      ],
    );
  }

  Widget _buildList() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      if (_error != null) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _loadMore, child: const Text('重试')),
            ],
          ),
        );
      }
      return const Center(child: Text('暂无回复'));
    }
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(vertical: 8),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      cacheExtent: 5 * 110,
      itemCount: _items.length + 1,
      itemBuilder: (context, index) {
        if (index == _items.length) return _buildFooter();
        final comment = _items[index];
        return _CommentTile(
          comment: comment,
          platform: widget.item.platform,
          isAuthor: _isVideoAuthor(widget.item, comment),
          onAvatarTap: () =>
              _openCommentAuthorProfile(context, widget.item.platform, comment),
        );
      },
    );
  }

  Widget _buildFooter() {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Center(
        child: TextButton(onPressed: _loadMore, child: const Text('加载失败，重试')),
      );
    }
    if (_hasMore) {
      return Center(
        child: TextButton(onPressed: _loadMore, child: const Text('加载更多回复')),
      );
    }
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Center(child: Text('没有更多回复了')),
    );
  }

  Widget _buildComposer() {
    return _glassCommentComposer(
      context: context,
      controller: _input,
      hint: _hint,
      canSend: _canSend,
      sending: _sending,
      onSend: _send,
      isDouyin: widget.item.isDouyin,
      mentions: {
        if (widget.item.authorName.trim().isNotEmpty)
          widget.item.authorName.trim(),
        if (widget.root.userName.trim().isNotEmpty) widget.root.userName.trim(),
        for (final item in _items)
          if (item.userName.trim().isNotEmpty) item.userName.trim(),
      }.toList(),
    );
  }
}

bool _isVideoAuthor(ReelEntry item, CommentData comment) {
  final ids = <String>{item.authorId, item.authorUid}
    ..removeWhere((value) => value.isEmpty);
  if (ids.isEmpty) return false;
  return ids.contains(comment.userId) ||
      (comment.userSecUid.isNotEmpty && ids.contains(comment.userSecUid));
}

void _showCommentImage(BuildContext context, String url, String platform) {
  showDialog<void>(
    context: context,
    barrierColor: AppColors.black.withValues(alpha: 0.92),
    builder: (dialogContext) => Dialog(
      backgroundColor: AppColors.transparent,
      insetPadding: const EdgeInsets.all(12),
      child: Stack(
        children: [
          InteractiveViewer(
            minScale: 0.8,
            maxScale: 4,
            child: Image.network(
              url,
              fit: BoxFit.contain,
              headers: _imageHeaders(platform),
              errorBuilder: (_, _, _) => const Center(
                child: Icon(
                  Icons.image_not_supported_outlined,
                  color: AppColors.white70,
                  size: AppIconSize.xxl,
                ),
              ),
            ),
          ),
          Positioned(
            right: 4,
            top: 4,
            child: IconButton(
              tooltip: '关闭',
              onPressed: () => Navigator.of(dialogContext).pop(),
              style: IconButton.styleFrom(
                backgroundColor: AppColors.black54,
                foregroundColor: AppColors.white,
              ),
              icon: const Icon(Icons.close),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Resolves the name shown after "author ▸" for a reply. Douyin exposes the
/// nested target as reply_to_username; Bilibili exposes only ids, so look the
/// target up among the replies currently loaded for the thread.
String commentReplyTargetName(
  CommentData root,
  CommentData reply,
  Iterable<CommentData> siblings,
) {
  final parent = reply.parentId;
  if (parent.isNotEmpty && parent == root.id) return '';
  final explicit = reply.replyToName.trim();
  if (explicit.isNotEmpty && explicit != root.userName) return explicit;
  if (parent.isNotEmpty) {
    for (final other in siblings) {
      if (other.id == parent) return other.userName;
    }
  }
  return '';
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({
    required this.comment,
    required this.platform,
    this.onViewReplies,
    this.onReply,
    this.onLike,
    this.onDislike,
    this.onAvatarTap,
    this.actionBusy = false,
    this.repliesExpanded = false,
    this.compact = false,
    this.isAuthor = false,
    this.replyToName = '',
  });

  final CommentData comment;
  final String platform;
  final bool isAuthor;
  final VoidCallback? onViewReplies;
  final VoidCallback? onReply;
  final VoidCallback? onLike;
  final VoidCallback? onDislike;
  final VoidCallback? onAvatarTap;
  final bool actionBusy;
  final bool repliesExpanded;
  final bool compact;
  final String replyToName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = _commentMetaText(comment);
    final likeLabel = _formatCount(comment.likeCount);
    final hasLikeLabel = comment.likeCount > 0;
    final textStyle = theme.textTheme.bodyLarge?.copyWith(
      fontSize: AppTextSize.bodyLarge,
      color: theme.colorScheme.onSurface,
      height: 1.3,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(16, compact ? 3 : 7, 16, compact ? 3 : 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onAvatarTap,
            child: _Avatar(
              url: comment.userAvatar,
              platform: platform,
              size: compact ? 20 : 36,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: InkWell(
                        onTap: onReply,
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                        child: Text(
                          comment.userName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: AppTextSize.bodySmall,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    if (isAuthor) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.like.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(
                            AppRadius.badgeSmall,
                          ),
                        ),
                        child: const Text(
                          '作者',
                          style: TextStyle(
                            color: AppColors.like,
                            fontSize: AppTextSize.caption,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (replyToName.isNotEmpty) ...[
                      const SizedBox(width: 4),
                      Icon(
                        Icons.play_arrow_rounded,
                        size: AppIconSize.micro,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 2),
                      Flexible(
                        child: Text(
                          replyToName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            height: 1.2,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                InkWell(
                  onTap: onReply,
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                  child: platform == 'douyin'
                      ? DouyinEmojiText(text: comment.text, style: textStyle)
                      : BilibiliEmojiText(
                          text: comment.text,
                          emotes: comment.emotes,
                          style: textStyle,
                        ),
                ),
                if (comment.pictures.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final url in comment.pictures.take(9))
                        GestureDetector(
                          onTap: () =>
                              _showCommentImage(context, url, platform),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            child: Image.network(
                              url,
                              width: 72,
                              height: 72,
                              fit: BoxFit.cover,
                              headers: _imageHeaders(platform),
                              errorBuilder: (_, _, _) => Container(
                                width: 72,
                                height: 72,
                                color: AppColors.white12,
                                child: const Icon(
                                  Icons.image_not_supported_outlined,
                                  color: AppColors.white70,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 3),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          if (meta.isNotEmpty)
                            Flexible(
                              child: Text(
                                meta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: AppTextSize.label,
                                  height: 1.2,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          if (meta.isNotEmpty && onReply != null)
                            const SizedBox(width: 8),
                          if (onReply != null)
                            _CommentMetaAction(label: '回复', onTap: onReply!),
                          if (onReply != null) const SizedBox(width: 2),
                          if (onLike != null)
                            _CommentReactionButton(
                              icon: comment.liked
                                  ? Icons.favorite
                                  : Icons.favorite_border,
                              label: hasLikeLabel ? likeLabel : null,
                              color: comment.liked
                                  ? AppColors.like
                                  : theme.colorScheme.onSurfaceVariant,
                              onTap: actionBusy ? null : onLike,
                              semanticsLabel:
                                  '${comment.liked ? '取消点赞' : '点赞'}${hasLikeLabel ? '，$likeLabel' : ''}',
                              toggled: comment.liked,
                            )
                          else
                            _CommentStaticLike(
                              label: hasLikeLabel ? likeLabel : null,
                            ),
                        ],
                      ),
                    ),
                    if (onDislike != null)
                      _CommentReactionButton(
                        icon: comment.downvoted
                            ? Icons.heart_broken
                            : Icons.heart_broken_outlined,
                        color: comment.downvoted
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurfaceVariant,
                        onTap: actionBusy ? null : onDislike,
                        semanticsLabel: comment.downvoted ? '取消点踩' : '点踩',
                        toggled: comment.downvoted,
                      ),
                  ],
                ),
                if (onViewReplies != null && comment.replyCount > 0)
                  _CommentRepliesExpander(
                    label: repliesExpanded
                        ? '收起'
                        : '展开 ${_formatCount(comment.replyCount)} 条回复',
                    expanded: repliesExpanded,
                    onTap: onViewReplies!,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommentMetaAction extends StatelessWidget {
  const _CommentMetaAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.xs),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 40, minHeight: 28),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: AppTextSize.label,
                height: 1.2,
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CommentStaticLike extends StatelessWidget {
  const _CommentStaticLike({this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.favorite_border,
          size: AppIconSize.sm,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        if (label != null) ...[
          const SizedBox(width: 3),
          Text(
            label!,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: AppTextSize.label,
              height: 1.2,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class _CommentRepliesExpander extends StatelessWidget {
  const _CommentRepliesExpander({
    required this.label,
    required this.expanded,
    required this.onTap,
  });

  final String label;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.xs),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(
            children: [
              Container(
                width: 20,
                height: 1,
                color: AppColors.white.withValues(alpha: 0.16),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: AppTextSize.label,
                  height: 1.2,
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: AppIconSize.label,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentReactionButton extends StatelessWidget {
  const _CommentReactionButton({
    required this.icon,
    required this.color,
    this.label,
    this.onTap,
    this.semanticsLabel,
    this.toggled,
  });

  final IconData icon;
  final Color color;
  final String? label;
  final VoidCallback? onTap;
  final String? semanticsLabel;
  final bool? toggled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.xs),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 40, minHeight: 28),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: AppIconSize.sm, color: color),
                if (label != null) ...[
                  const SizedBox(width: 3),
                  Text(
                    label!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: AppTextSize.label,
                      height: 1.2,
                      color: color,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (semanticsLabel == null) return target;
    return Semantics(
      button: true,
      label: semanticsLabel,
      toggled: toggled,
      excludeSemantics: true,
      onTap: onTap,
      child: target,
    );
  }
}

enum _ShareAction { copy, bilibili, douyin }

class _ShareActionSheet extends StatelessWidget {
  const _ShareActionSheet({required this.platform, required this.title});

  final String platform;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bili = BilibiliSession.isLoggedIn;
    final douyin = DouyinSession.isLoggedIn;
    return GlassPanel(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheetCompact),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '转发给朋友',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          if (title.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  title.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          if (bili)
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline),
              title: const Text('转发给 B站好友'),
              subtitle: const Text('通过 B站私信发送视频链接'),
              onTap: () => Navigator.of(context).pop(_ShareAction.bilibili),
            ),
          if (douyin)
            ListTile(
              leading: const Icon(Icons.person_add_alt_1),
              title: const Text('转发给抖音好友'),
              subtitle: const Text('通过抖音私信发送视频链接'),
              onTap: () => Navigator.of(context).pop(_ShareAction.douyin),
            ),
          if (!bili && !douyin)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('未登录 B站或抖音，暂时只能复制链接。'),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.link_rounded),
            title: const Text('复制链接'),
            onTap: () => Navigator.of(context).pop(_ShareAction.copy),
          ),
          if (platform == 'douyin' || platform == 'bilibili')
            const SizedBox(height: 4),
          SizedBox(height: _rootBottomInset(context)),
        ],
      ),
    );
  }
}

class _ShareFriend {
  const _ShareFriend({
    required this.id,
    required this.name,
    required this.avatar,
    required this.data,
  });

  final String id;
  final String name;
  final String avatar;
  final Map<String, dynamic> data;
}

class _ShareFriendPicker extends StatefulWidget {
  const _ShareFriendPicker({
    required this.platform,
    required this.text,
    this.biliCard,
  });

  final String platform;
  final String text;
  final Map<String, dynamic>? biliCard;

  @override
  State<_ShareFriendPicker> createState() => _ShareFriendPickerState();
}

class _ShareFriendPickerState extends State<_ShareFriendPicker> {
  final _search = TextEditingController();
  final _friends = <_ShareFriend>[];
  bool _loading = true;
  String? _error;
  String? _sendingId;
  String? _sendError;
  _ShareFriend? _lastFailed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      if (widget.platform == 'bilibili') {
        final cookie = BilibiliSession.cookie;
        if (cookie == null || cookie.isEmpty) {
          throw StateError('请先登录 B站');
        }
        final raw = await bilibiliDmSessionsJson(
          cookie: cookie,
          sessionType: 4,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final code = decoded['code'];
        if (code != null && code != 0) {
          throw StateError('code=$code ${decoded['message'] ?? ''}');
        }
        final data =
            (decoded['data'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{};
        final sessionList = (data['session_list'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => item.cast<String, dynamic>())
            .toList();
        final profiles = await DmCache.loadProfiles() ?? const {};
        final cachedSessions =
            await DmCache.loadSessions(mutual: false) ?? const [];
        final cachedNames = <String, Map<String, dynamic>>{};
        for (final cached in cachedSessions) {
          final id = '${cached['talker_id'] ?? ''}'.trim();
          final info = (cached['account_info'] as Map?)
              ?.cast<String, dynamic>();
          if (id.isNotEmpty && info != null) cachedNames[id] = info;
        }
        final fetchedNames = <String, Map<String, String>>{};
        final ids = <String>{
          for (final session in sessionList)
            if (int.tryParse('${session['session_type'] ?? ''}') == 1)
              '${session['talker_id'] ?? ''}'.trim(),
        }.where((id) => id.isNotEmpty).take(50).toList();
        if (ids.isNotEmpty) {
          try {
            final cardsRaw = await bilibiliUserCardsJson(
              cookie: cookie,
              uids: ids.join(','),
            );
            final cards = jsonDecode(cardsRaw) as Map<String, dynamic>;
            final cardsCode = cards['code'];
            if (cardsCode == null || cardsCode == 0) {
              void addCard(Object? key, Object? value) {
                if (value is! Map) return;
                final card = value.cast<String, dynamic>();
                final mid = '${card['mid'] ?? key ?? ''}'.trim();
                final name = '${card['name'] ?? ''}'.trim();
                final avatar = '${card['face'] ?? ''}'.trim();
                if (mid.isNotEmpty && (name.isNotEmpty || avatar.isNotEmpty)) {
                  fetchedNames[mid] = {'name': name, 'avatar': avatar};
                }
              }

              final cardsData = cards['data'];
              if (cardsData is List) {
                for (final item in cardsData) {
                  addCard(null, item);
                }
              } else if (cardsData is Map) {
                for (final entry in cardsData.entries) {
                  addCard(entry.key, entry.value);
                }
              }
            }
          } catch (_) {
            // Keep numeric fallback names when the batch card request fails.
          }
        }
        for (final session in sessionList) {
          final sessionType = int.tryParse('${session['session_type'] ?? ''}');
          if (sessionType != null && sessionType != 1) continue;
          final id = '${session['talker_id'] ?? ''}'.trim();
          if (id.isEmpty) continue;
          final info = (session['account_info'] as Map?)
              ?.cast<String, dynamic>();
          final cachedInfo = cachedNames[id];
          final profile = profiles[id];
          final fetched = fetchedNames[id];
          var name = '${info?['name'] ?? ''}'.trim();
          if (name.isEmpty) name = '${cachedInfo?['name'] ?? ''}'.trim();
          if (name.isEmpty && profile is Map) {
            name = '${profile['name'] ?? ''}'.trim();
          }
          if (name.isEmpty) name = '${fetched?['name'] ?? ''}'.trim();
          var avatar = '${info?['pic_url'] ?? ''}'.trim();
          if (avatar.isEmpty) avatar = '${cachedInfo?['pic_url'] ?? ''}'.trim();
          if (avatar.isEmpty && profile is Map) {
            avatar = '${profile['avatar'] ?? ''}'.trim();
          }
          if (avatar.isEmpty) avatar = '${fetched?['avatar'] ?? ''}'.trim();
          _friends.add(
            _ShareFriend(
              id: id,
              name: name.isEmpty ? 'B站用户 $id' : name,
              avatar: avatar,
              data: session,
            ),
          );
        }
      } else if (widget.platform == 'douyin') {
        if (!DouyinSession.isLoggedIn) {
          throw StateError('请先登录抖音');
        }
        final raw = await douyinDmConversationsJson();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final list = (decoded['conversations'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => item.cast<String, dynamic>());
        for (final conversation in list) {
          final id = '${conversation['conversationId'] ?? ''}'.trim();
          if (id.isEmpty) continue;
          final remark = '${conversation['remarkName'] ?? ''}'.trim();
          final name = '${conversation['name'] ?? ''}'.trim();
          final nickname = '${conversation['nickname'] ?? ''}'.trim();
          _friends.add(
            _ShareFriend(
              id: id,
              name: remark.isNotEmpty
                  ? remark
                  : (name.isNotEmpty
                        ? name
                        : (nickname.isNotEmpty ? nickname : '抖音好友')),
              avatar: '${conversation['avatar'] ?? ''}',
              data: conversation,
            ),
          );
        }
      } else {
        throw StateError('当前平台暂不支持转发');
      }
      if (!mounted) return;
      setState(() {
        _friends.sort((a, b) => a.name.compareTo(b.name));
        _loading = false;
        _error = null;
      });
      debugPrint('[share] ${widget.platform} friends=${_friends.length}');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载好友失败：$e';
      });
    }
  }

  Future<void> _send(_ShareFriend friend) async {
    if (_sendingId != null) return;
    setState(() {
      _sendingId = friend.id;
      _sendError = null;
      _lastFailed = null;
    });
    try {
      if (widget.platform == 'bilibili') {
        final cookie = BilibiliSession.cookie;
        if (cookie == null || cookie.isEmpty) throw StateError('请先登录 B站');
        final receiverId = int.tryParse(friend.id);
        if (receiverId == null) throw StateError('无效的 B站好友 ID');
        final payload = widget.biliCard == null
            ? widget.text
            : '__tomuch_share_card__${jsonEncode(widget.biliCard)}';
        final raw = await bilibiliDmSendJson(
          cookie: cookie,
          receiverId: BigInt.from(receiverId),
          text: payload,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final code = decoded['code'];
        if (code != null && code != 0) {
          throw StateError('${decoded['message'] ?? '发送失败'} (code=$code)');
        }
      } else {
        if (!DouyinSession.hasTicketGuard) {
          throw StateError(DouyinSession.ticketGuardMissingMessage);
        }
        final conversation = friend.data;
        final shortId = '${conversation['conversationShortId'] ?? ''}'.trim();
        final type =
            int.tryParse('${conversation['conversationType'] ?? ''}') ?? 1;
        final ticket = '${conversation['ticket'] ?? ''}'.trim();
        final raw = await douyinDmSendTextJson(
          conversationId: friend.id,
          conversationShortId: shortId,
          conversationType: type,
          ticket: ticket,
          text: widget.text,
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        if (decoded['ok'] == false) {
          throw StateError('${decoded['message'] ?? '发送失败'}');
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(friend.name);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sendError = '发送失败：$e';
        _lastFailed = friend;
        _sendingId = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _search.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? _friends
        : _friends
              .where(
                (friend) =>
                    friend.name.toLowerCase().contains(query) ||
                    friend.id.contains(query),
              )
              .toList();
    return GlassPanel(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheetCompact),
      ),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.66,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.platform == 'bilibili' ? '转发给 B站好友' : '转发给抖音好友',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: '搜索好友',
                  prefixIcon: Icon(Icons.search),
                  isDense: true,
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _loading ? null : _load,
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            if (_sendError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _sendError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                    if (_lastFailed != null)
                      TextButton(
                        onPressed: _sendingId == null
                            ? () => _send(_lastFailed!)
                            : null,
                        child: const Text('重试'),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : filtered.isEmpty
                  ? const Center(child: Text('暂无可转发的好友'))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final friend = filtered[index];
                        final sending = _sendingId == friend.id;
                        return ListTile(
                          leading: _Avatar(
                            url: friend.avatar,
                            platform: widget.platform,
                            size: 36,
                          ),
                          title: Text(
                            friend.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.send_rounded,
                                  size: AppIconSize.sm,
                                ),
                          onTap: _sendingId == null
                              ? () => _send(friend)
                              : null,
                        );
                      },
                    ),
            ),
            SizedBox(height: _rootBottomInset(context)),
          ],
        ),
      ),
    );
  }
}
