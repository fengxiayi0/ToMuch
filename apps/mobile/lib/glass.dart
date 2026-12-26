import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design_tokens.dart';

const Color kGlassBgTop = AppColors.glassTop;
const Color kGlassBgMid = AppColors.glassMid;
const Color kGlassBgBottom = AppColors.glassBottom;
const Color kGlassAccentBlue = AppColors.accentBlue;
const Color kGlassAccentViolet = AppColors.accentViolet;
const Color kGlassAccentCyan = AppColors.accentCyan;

/// Backdrop blur re-reads and blurs the moving video underneath every frame.
/// Keep the glass gradient/shadow, but skip the backdrop pass on both mobile
/// platforms; the native Android/HAP video surfaces make it especially costly.
const bool kUseGlassBlur = GlassPolicy.blurEnabled;

const SystemUiOverlayStyle kAppOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: AppColors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: AppColors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarDividerColor: AppColors.transparent,
);

ThemeData buildArchipelagoTheme() {
  const primary = AppColors.primary;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: primary,
        brightness: Brightness.dark,
      ).copyWith(
        surface: AppColors.surface,
        surfaceContainerLowest: AppColors.background,
        surfaceContainerLow: AppColors.surfaceLow,
        surfaceContainer: AppColors.surfaceContainer,
        surfaceContainerHigh: AppColors.surfaceHigh,
        surfaceContainerHighest: AppColors.surfaceHighest,
        onSurface: AppColors.textPrimary,
        onSurfaceVariant: AppColors.textSecondary,
        outline: AppColors.outline,
        outlineVariant: AppColors.outlineVariant,
        primary: primary,
        onPrimary: AppColors.onPrimary,
        primaryContainer: AppColors.primaryContainer,
        onPrimaryContainer: AppColors.onPrimaryContainer,
        secondary: AppColors.secondary,
        secondaryContainer: AppColors.secondaryContainer,
        onSecondaryContainer: AppColors.onSecondaryContainer,
        tertiary: AppColors.tertiary,
        error: AppColors.error,
        errorContainer: AppColors.errorContainer,
        onErrorContainer: AppColors.onErrorContainer,
        surfaceTint: AppColors.transparent,
      );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    canvasColor: AppColors.background,
    primaryColor: primary,
    splashColor: AppColors.white.withValues(alpha: 0.07),
    highlightColor: AppColors.white.withValues(alpha: 0.04),
    hoverColor: AppColors.white.withValues(alpha: 0.04),
    focusColor: AppColors.white.withValues(alpha: 0.06),
    dividerColor: AppColors.white.withValues(alpha: 0.09),
    disabledColor: AppColors.white.withValues(alpha: 0.28),
    hintColor: AppColors.white54,
    iconTheme: const IconThemeData(
      color: AppColors.white,
      size: AppIconSize.lg,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.transparent,
      surfaceTintColor: AppColors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: AppColors.white,
      iconTheme: IconThemeData(color: AppColors.white, size: AppIconSize.lg),
      titleTextStyle: TextStyle(
        color: AppColors.white,
        fontSize: AppTextSize.titleLarge,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
      ),
      systemOverlayStyle: kAppOverlayStyle,
    ),
    cardTheme: const CardThemeData(
      color: AppColors.surfaceCard,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.xxl)),
        side: BorderSide(color: AppColors.borderStrong, width: 0.8),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.white.withValues(alpha: 0.06),
      hintStyle: TextStyle(color: AppColors.white54),
      labelStyle: TextStyle(color: AppColors.white.withValues(alpha: 0.72)),
      prefixIconColor: AppColors.white.withValues(alpha: 0.62),
      suffixIconColor: AppColors.white.withValues(alpha: 0.62),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        borderSide: BorderSide(color: AppColors.white.withValues(alpha: 0.12)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        borderSide: BorderSide(color: AppColors.white.withValues(alpha: 0.12)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        borderSide: const BorderSide(color: primary, width: 1.2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        borderSide: BorderSide(color: scheme.error),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: primary,
        foregroundColor: AppColors.white,
        disabledBackgroundColor: AppColors.white.withValues(alpha: 0.1),
        disabledForegroundColor: AppColors.white.withValues(alpha: 0.35),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.cardSmall),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.white,
        disabledForegroundColor: AppColors.white.withValues(alpha: 0.32),
        side: BorderSide(color: AppColors.white.withValues(alpha: 0.24)),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.cardSmall),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.primarySoft,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? AppColors.white.withValues(alpha: 0.28)
              : AppColors.white.withValues(alpha: 0.78),
        ),
        overlayColor: WidgetStatePropertyAll(
          AppColors.white.withValues(alpha: 0.08),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.white.withValues(alpha: 0.05),
      selectedColor: scheme.primary.withValues(alpha: 0.24),
      disabledColor: AppColors.white.withValues(alpha: 0.03),
      side: BorderSide(color: AppColors.white.withValues(alpha: 0.13)),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        color: AppColors.white.withValues(alpha: 0.72),
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        color: AppColors.white,
        fontWeight: FontWeight.w600,
      ),
      checkmarkColor: AppColors.secondaryLighter,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      surfaceTintColor: AppColors.transparent,
    ),
    listTileTheme: ListTileThemeData(
      tileColor: AppColors.transparent,
      textColor: AppColors.white,
      iconColor: AppColors.white.withValues(alpha: 0.72),
      titleTextStyle: const TextStyle(
        color: AppColors.white,
        fontSize: AppTextSize.bodyLarge,
        fontWeight: FontWeight.w600,
      ),
      subtitleTextStyle: TextStyle(
        color: AppColors.white.withValues(alpha: 0.55),
        fontSize: AppTextSize.bodySmall,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: AppColors.white.withValues(alpha: 0.09),
      thickness: 1,
      space: 1,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.transparent,
      modalBackgroundColor: AppColors.transparent,
      surfaceTintColor: AppColors.transparent,
      elevation: 0,
      modalElevation: 0,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: AppColors.surfaceDialog,
      surfaceTintColor: AppColors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.sheet)),
        side: BorderSide(color: AppColors.borderSubtle, width: 0.8),
      ),
      titleTextStyle: TextStyle(
        color: AppColors.white,
        fontSize: AppTextSize.title,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: TextStyle(
        color: AppColors.white70,
        fontSize: AppTextSize.body,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.surfaceSnack,
      contentTextStyle: const TextStyle(
        color: AppColors.white,
        fontSize: AppTextSize.bodySmall,
      ),
      actionTextColor: AppColors.secondarySoft,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.white.withValues(alpha: 0.1)),
      ),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.surfaceSnack,
      surfaceTintColor: AppColors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.white.withValues(alpha: 0.12)),
      ),
      textStyle: const TextStyle(
        color: AppColors.white,
        fontSize: AppTextSize.body,
      ),
    ),
    tooltipTheme: TooltipThemeData(
      textStyle: const TextStyle(
        color: AppColors.white,
        fontSize: AppTextSize.label,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.white.withValues(alpha: 0.1)),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: AppColors.primaryLight,
      linearTrackColor: AppColors.white.withValues(alpha: 0.08),
      circularTrackColor: AppColors.white.withValues(alpha: 0.08),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: AppColors.primaryLight,
      selectionColor: AppColors.primaryFaint,
      selectionHandleColor: AppColors.primaryLight,
    ),
  );
}

/// Dark, softly lit backdrop used behind every non-video page. The radial
/// glows give the translucent panels something visible to blur.
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [kGlassBgTop, kGlassBgMid, kGlassBgBottom],
              stops: [0, 0.48, 1],
            ),
          ),
        ),
        const Positioned(
          top: -150,
          left: -110,
          child: _Glow(size: 430, color: kGlassAccentBlue, alpha: 0.26),
        ),
        const Positioned(
          top: 90,
          right: -170,
          child: _Glow(size: 390, color: kGlassAccentViolet, alpha: 0.18),
        ),
        const Positioned(
          bottom: -190,
          left: 30,
          child: _Glow(size: 380, color: kGlassAccentCyan, alpha: 0.1),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColors.transparent,
                AppColors.transparent,
                AppColors.scrimMedium,
              ],
              stops: [0, 0.62, 1],
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.size, required this.color, required this.alpha});

  final double size;
  final Color color;
  final double alpha;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color.withValues(alpha: alpha),
              color.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}

class GlassScaffold extends StatelessWidget {
  const GlassScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.resizeToAvoidBottomInset = true,
  });

  final PreferredSizeWidget? appBar;
  final Widget body;
  final bool resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    return AppBackdrop(
      child: Scaffold(
        backgroundColor: AppColors.transparent,
        appBar: appBar,
        body: SafeArea(top: appBar == null, bottom: true, child: body),
        resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      ),
    );
  }
}

/// A dark translucent panel with a blurred backdrop. Use with a margin for
/// cards, or full-width/zero-margin for sheets and composer bars.
/// Backdrop blur that can be disabled on platforms where blurring the moving
/// video under translucent chrome is too expensive.
class GlassBlur extends StatelessWidget {
  const GlassBlur({
    super.key,
    required this.blur,
    required this.child,
    this.tier = GlassSurfaceTier.navigation,
  });

  final double blur;
  final Widget child;
  final GlassSurfaceTier tier;

  @override
  Widget build(BuildContext context) {
    if (!GlassPolicy.allowsBlur(tier)) return child;
    final sigma = blur.clamp(0.0, GlassPolicy.maxBlurSigma).toDouble();
    return BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
      child: child,
    );
  }
}

class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.margin = EdgeInsets.zero,
    this.padding = EdgeInsets.zero,
    this.borderRadius = const BorderRadius.all(Radius.circular(AppRadius.xxl)),
    this.blur = 24,
    this.tier = GlassSurfaceTier.globalPanel,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;
  final BorderRadius borderRadius;
  final double blur;
  final GlassSurfaceTier tier;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    final tappable = onTap == null
        ? content
        : InkWell(
            onTap: onTap,
            borderRadius: borderRadius,
            splashColor: AppColors.white.withValues(alpha: 0.08),
            highlightColor: AppColors.white.withValues(alpha: 0.04),
            child: content,
          );
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: [
            BoxShadow(
              color: AppColors.black.withValues(alpha: 0.34),
              blurRadius: 28,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: borderRadius,
          child: Builder(
            builder: (context) {
              final content = DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: borderRadius,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.glassPanelStart,
                      AppColors.glassPanelEnd,
                    ],
                  ),
                  border: Border.all(
                    color: AppColors.white.withValues(alpha: 0.13),
                    width: 0.8,
                  ),
                ),
                child: Material(color: AppColors.transparent, child: tappable),
              );
              if (!GlassPolicy.allowsBlur(tier)) return content;
              final sigma = blur
                  .clamp(0.0, GlassPolicy.maxBlurSigma)
                  .toDouble();
              return BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: content,
              );
            },
          ),
        ),
      ),
    );
  }
}

class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        trailing == null ? AppSpacing.lg : AppSpacing.xs,
        AppSpacing.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontSize: AppTextSize.display,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: AppTextSize.body,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Inline error/notice state used inside lists and conversation pages.
/// It keeps the message text intact, but replaces raw red Text with a
/// consistent, readable glass-like notice.
class AppInlineNotice extends StatelessWidget {
  const AppInlineNotice({
    super.key,
    required this.message,
    this.icon = Icons.error_outline_rounded,
    this.compact = false,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final IconData icon;
  final bool compact;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: compact ? AppSpacing.sm : AppSpacing.md,
      ),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: AppColors.error.withValues(alpha: 0.34),
          width: 0.8,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            color: AppColors.error,
            size: compact ? AppIconSize.xs : AppIconSize.sm,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Semantics(
              container: true,
              liveRegion: true,
              label: message,
              child: ExcludeSemantics(
                child: Text(
                  message,
                  style: TextStyle(
                    color: AppColors.error,
                    fontSize: compact
                        ? AppTextSize.label
                        : AppTextSize.bodySmall,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ),
          if (actionLabel != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.error,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                minimumSize: const Size(0, AppLayout.touchTarget),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(actionLabel!),
            ),
        ],
      ),
    );
  }
}

/// Shared 44x44 glass icon button for video/overlay controls. It never uses
/// BackdropFilter; the glass look is gradient + border + shadow.
class AppGlassIconButton extends StatelessWidget {
  const AppGlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.label,
    this.size = AppLayout.touchTarget,
    this.iconSize = AppIconSize.lg,
    this.selected = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? label;
  final double size;
  final double iconSize;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final button = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: selected
                ? [
                    AppColors.primary.withValues(alpha: 0.58),
                    AppColors.accentViolet.withValues(alpha: 0.38),
                  ]
                : const [AppColors.navGlassTop, AppColors.navGlassBottom],
          ),
          border: Border.all(
            color: selected
                ? AppColors.primarySoft.withValues(alpha: 0.74)
                : AppColors.white.withValues(alpha: 0.16),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.black.withValues(alpha: 0.24),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Icon(icon, color: AppColors.white, size: iconSize),
      ),
    );
    if (label == null) return button;
    return Semantics(button: true, label: label, child: button);
  }
}

class PlatformBadge extends StatelessWidget {
  const PlatformBadge({
    super.key,
    required this.platform,
    this.compact = false,
  });

  final String platform;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isDouyin = platform == 'douyin';
    final isDouyu = platform == 'douyu';
    final isHuya = platform == 'huya';
    final label = isHuya ? '虎牙' : (isDouyu ? '斗鱼' : (isDouyin ? '抖音' : 'B站'));
    final color = isHuya
        ? AppColors.huyaBrand
        : (isDouyu
              ? AppColors.douyuBrand
              : (isDouyin ? AppColors.douyinBrand : AppColors.bilibiliBrand));
    final foreground =
        Color.lerp(AppColors.white, color, 0.22) ?? AppColors.white;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? AppSpacing.xs + 1 : AppSpacing.xs + 2,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppRadius.badge),
        border: Border.all(color: color.withValues(alpha: 0.55), width: 0.8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: foreground,
          fontSize: compact ? AppTextSize.caption : AppTextSize.label,
          fontWeight: FontWeight.w700,
          height: 1.1,
        ),
      ),
    );
  }
}
