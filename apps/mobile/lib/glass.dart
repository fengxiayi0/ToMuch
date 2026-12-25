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
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarDividerColor: Colors.transparent,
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
        surfaceTint: Colors.transparent,
      );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    canvasColor: AppColors.background,
    primaryColor: primary,
    splashColor: Colors.white.withValues(alpha: 0.07),
    highlightColor: Colors.white.withValues(alpha: 0.04),
    hoverColor: Colors.white.withValues(alpha: 0.04),
    focusColor: Colors.white.withValues(alpha: 0.06),
    dividerColor: Colors.white.withValues(alpha: 0.09),
    disabledColor: Colors.white.withValues(alpha: 0.28),
    hintColor: Colors.white.withValues(alpha: 0.32),
    iconTheme: const IconThemeData(color: Colors.white, size: 22),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: Colors.white,
      iconTheme: IconThemeData(color: Colors.white, size: 22),
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
      ),
      systemOverlayStyle: kAppOverlayStyle,
    ),
    cardTheme: const CardThemeData(
      color: Color(0xCC1A1F2E),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.xxl)),
        side: BorderSide(color: AppColors.borderStrong, width: 0.8),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.06),
      hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.36)),
      labelStyle: TextStyle(color: Colors.white.withValues(alpha: 0.72)),
      prefixIconColor: Colors.white.withValues(alpha: 0.62),
      suffixIconColor: Colors.white.withValues(alpha: 0.62),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: primary, width: 1.2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.error),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: Colors.white.withValues(alpha: 0.1),
        disabledForegroundColor: Colors.white.withValues(alpha: 0.35),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white.withValues(alpha: 0.32),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFFAEBFFF),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? Colors.white.withValues(alpha: 0.28)
              : Colors.white.withValues(alpha: 0.78),
        ),
        overlayColor: WidgetStatePropertyAll(
          Colors.white.withValues(alpha: 0.08),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white.withValues(alpha: 0.05),
      selectedColor: scheme.primary.withValues(alpha: 0.24),
      disabledColor: Colors.white.withValues(alpha: 0.03),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.13)),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        color: Colors.white.withValues(alpha: 0.72),
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
      checkmarkColor: const Color(0xFFB9C7FF),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      surfaceTintColor: Colors.transparent,
    ),
    listTileTheme: ListTileThemeData(
      tileColor: Colors.transparent,
      textColor: Colors.white,
      iconColor: Colors.white.withValues(alpha: 0.72),
      titleTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      subtitleTextStyle: TextStyle(
        color: Colors.white.withValues(alpha: 0.55),
        fontSize: 13,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: Colors.white.withValues(alpha: 0.09),
      thickness: 1,
      space: 1,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      modalBackgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: Color(0xF21A1F2D),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
        side: BorderSide(color: Color(0x24FFFFFF), width: 0.8),
      ),
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: TextStyle(color: Colors.white70, fontSize: 14),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xF01A1F2D),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
      actionTextColor: const Color(0xFFB5C4FF),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
      ),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: const Color(0xF01A1F2D),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 14),
    ),
    tooltipTheme: TooltipThemeData(
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: const Color(0xFF9FB1FF),
      linearTrackColor: Colors.white.withValues(alpha: 0.08),
      circularTrackColor: Colors.white.withValues(alpha: 0.08),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: const Color(0xFF9FB1FF),
      selectionColor: const Color(0x5C6C7CFF),
      selectionHandleColor: const Color(0xFF9FB1FF),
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
              colors: [Color(0x00000000), Color(0x00000000), Color(0x7A000000)],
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
        backgroundColor: Colors.transparent,
        appBar: appBar,
        body: SafeArea(
          top: appBar == null,
          bottom: true,
          left: false,
          right: false,
          child: body,
        ),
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
            splashColor: Colors.white.withValues(alpha: 0.08),
            highlightColor: Colors.white.withValues(alpha: 0.04),
            child: content,
          );
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.34),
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
                    color: Colors.white.withValues(alpha: 0.13),
                    width: 0.8,
                  ),
                ),
                child: Material(color: Colors.transparent, child: tappable),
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
    final label = isDouyu ? '斗鱼' : (isDouyin ? '抖音' : 'B站');
    final color = isDouyu
        ? const Color(0xFFFF7A00)
        : (isDouyin ? const Color(0xFFFE2C55) : const Color(0xFF00AEEC));
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white,
          fontSize: compact ? 11 : 12,
          fontWeight: FontWeight.w700,
          height: 1.1,
        ),
      ),
    );
  }
}
