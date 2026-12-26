import 'package:flutter/material.dart';

/// ToMuch design tokens. See docs/design/design-system.md.
/// Keep page-specific hardcoded values out of new code; migrate legacy values
/// opportunistically rather than changing visuals during a refactor.
abstract final class AppColors {
  static const background = Color(0xFF070A12);
  static const surface = Color(0xFF0C101A);
  static const surfaceLow = Color(0xFF0D111C);
  static const surfaceContainer = Color(0xFF111624);
  static const surfaceHigh = Color(0xFF171C2C);
  static const surfaceHighest = Color(0xFF1D2336);
  static const surfaceCard = Color(0xCC1A1F2E);
  static const surfaceDialog = Color(0xF21A1F2D);
  static const surfaceMenu = Color(0xF01A1F2D);
  static const surfaceSnack = Color(0xF01A1F2D);

  static const primary = Color(0xFF6C7CFF);
  static const primarySoft = Color(0xFFAEBFFF);
  static const primaryContainer = Color(0xFF2C3B7A);
  static const onPrimaryContainer = Color(0xFFE0E7FF);
  static const onPrimary = Colors.white;
  static const secondary = Color(0xFFB4C4FF);
  static const secondaryContainer = Color(0xFF2A3357);
  static const onSecondaryContainer = Color(0xFFE4EAFF);
  static const tertiary = Color(0xFF7ED8FF);
  static const error = Color(0xFFFF7586);
  static const errorContainer = Color(0xFF4A151F);
  static const onErrorContainer = Color(0xFFFFD7DB);

  static const textPrimary = Color(0xFFF3F6FF);
  static const textSecondary = Color(0xFFA8B0C6);
  static const textTertiary = Color(0xFF727A93);
  static const textOnVideo = Colors.white;
  static const textOnVideoSecondary = Colors.white70;
  static const textOnVideoMuted = Colors.white60;
  static const textOnVideoDisabled = Colors.white38;

  // Primitive Material-compatible aliases. Pages use these instead of
  // importing raw Colors.* so the palette has one traceable definition.
  static const white = Colors.white;
  static const white70 = Colors.white70;
  static const white60 = Colors.white60;
  static const white54 = Colors.white54;
  static const white38 = Colors.white38;
  static const white24 = Colors.white24;
  static const white12 = Colors.white12;
  static const white10 = Colors.white10;
  static const black = Colors.black;
  static const black87 = Colors.black87;
  static const black54 = Colors.black54;
  static const black45 = Colors.black45;
  static const black26 = Colors.black26;
  static const transparent = Colors.transparent;
  static const orangeAccent = Colors.orangeAccent;
  static const redAccent = Colors.redAccent;

  // Platform/status accents extracted from existing page-level values.
  static const like = Color(0xFFFF2D55);
  static const likeSoft = Color(0xFFFF5C8A);
  static const likePlay = Color(0xFFFF6F7D);
  static const interactionBlue = Color(0xFF6C8CFF);
  static const interactionCyan = Color(0xFF4AC7C7);
  static const noticeText = Color(0xFFAABCFF);
  static const noticeBg = Color(0xFF1E2A4D);
  static const warningBg = Color(0xFF3A2A16);
  static const warningText = Color(0xFFFFD08A);
  static const warningOrange = Color(0xFFFF8A3D);
  static const mediaBg = Color(0xFF3A1E26);
  static const mediaPlaceholder = Color(0xFF1A1A1A);
  static const iconChipBg = Color(0xFF171C2B);
  static const navLightActive = Color(0xFF111318);
  static const success = Color(0xFF7CFFB2);
  static const liveGreen = Color(0xFF7FE08B);
  static const liveBlue = Color(0xFF8AB4FF);
  static const livePaleBlue = Color(0xFFA9C7FF);
  static const livePurple = Color(0xFFD6A2FF);
  static const liveOrange = Color(0xFFFFC16B);
  static const liveRed = Color(0xFFFF6B6B);
  static const livePink = Color(0xFFFF9CB2);
  static const liveBadgeRed = Color(0xFFFF3B5C);
  static const liveAdminGold = Color(0xFFFFD66B);
  static const primaryLight = Color(0xFF9FB1FF);
  static const secondarySoft = Color(0xFFB5C4FF);
  static const secondaryLighter = Color(0xFFB9C7FF);
  static const bilibiliBrand = Color(0xFF00AEEC);
  static const douyinBrand = Color(0xFFFE2C55);
  static const douyuBrand = Color(0xFFFF7A00);
  static const huyaBrand = Color(0xFFFF9600);
  static const zhihuBrand = Color(0xFF1772F6);
  static const weiboBrand = Color(0xFFFF8200);
  static const xiaohongshuBrand = Color(0xFFFF2442);
  static const dmMineBubble = Color(0xC2344A86);
  static const dmCard = Color(0xE61A1F2E);
  static const scrimFaint = Color(0x14000000);
  static const scrimSoft = Color(0x4D000000);
  static const scrimMedium = Color(0x7A000000);
  static const primaryFaint = Color(0x5C6C7CFF);
  static const navGlassTop = Color(0x9A1A1D24);
  static const navGlassBottom = Color(0x8C0A0C10);
  static const navGlassLightTop = Color(0xCCFFFFFF);
  static const navGlassLightBottom = Color(0xA6EEF1F7);

  static const outline = Color(0xFF727A93);
  static const outlineVariant = Color(0xFF2B3246);
  static const divider = Color(0x17FFFFFF);
  static const borderSubtle = Color(0x24FFFFFF);
  static const borderStrong = Color(0x22FFFFFF);

  static const glassTop = Color(0xFF11172C);
  static const glassMid = Color(0xFF080C16);
  static const glassBottom = Color(0xFF04060B);
  static const accentBlue = Color(0xFF5B7CFF);
  static const accentViolet = Color(0xFF9B5CFF);
  static const accentCyan = Color(0xFF2DC7FF);
  static const glassPanelStart = Color(0xCC20273B);
  static const glassPanelEnd = Color(0xB3131724);
}

abstract final class AppSpacing {
  static const xxs = 2.0;
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const xxl = 24.0;
  static const xxxl = 32.0;
  static const x4 = 40.0;
}

abstract final class AppRadius {
  static const hairline = 2.0;
  static const progress = 3.0;
  static const badgeSmall = 5.0;
  static const badge = 6.0;
  static const avatar = 7.0;
  static const xs = 8.0;
  static const sm = 10.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const cardSmall = 14.0;
  static const xxl = 22.0;
  static const chip = 18.0;
  static const sheet = 24.0;
  static const sheetCompact = 26.0;
  static const sheetLarge = 28.0;
  static const pill = 999.0;
}

abstract final class AppTextSize {
  static const display = 28.0;
  static const headline = 24.0;
  static const titleLarge = 20.0;
  static const title = 18.0;
  static const titleSmall = 16.0;
  static const subtitle = 17.0;
  static const bodyLarge = 15.0;
  static const body = 14.0;
  static const bodySmall = 13.0;
  static const label = 12.0;
  static const caption = 11.0;
}

abstract final class AppIconSize {
  static const micro = 10.0;
  static const tiny = 12.0;
  static const caption = 14.0;
  static const label = 15.0;
  static const xs = 16.0;
  static const subtitle = 17.0;
  static const sm = 18.0;
  static const md = 20.0;
  static const lg = 22.0;
  static const xl = 24.0;
  static const xxl = 28.0;
}

abstract final class AppMotion {
  static const fast = Duration(milliseconds: 120);
  static const normal = Duration(milliseconds: 170);
  static const page = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 320);
  static const curveOut = Curves.easeOutCubic;
  static const curveStandard = Curves.easeOut;
}

abstract final class AppLayout {
  static const navHeight = 58.0;
  static const navBottomMargin = 8.0;
  static const navHorizontalPadding = 18.0;
  static const navIcon = 20.0;
  static const navLabel = 12.0;
  static const navSelectedRadius = 18.0;
  static const touchTarget = 44.0;
  static const pageHorizontal = 16.0;
}

/// Glass material tiers. Blur is an opt-in, performance-budgeted material;
/// it must never be used over video, scrolling lists, or live danmaku.
enum GlassSurfaceTier {
  navigation,
  modal,
  globalPanel,
  videoOverlay,
  scrollingList,
}

abstract final class GlassPolicy {
  /// Current production choice: blur is disabled on both mobile platforms.
  static const bool blurEnabled = false;

  /// Only low-frequency chrome may ever use blur. This is intentionally empty
  /// in practice while [blurEnabled] is false; keep the classification so a
  /// future blur experiment cannot silently opt in video/list surfaces.
  static const Set<GlassSurfaceTier> blurEligible = {
    GlassSurfaceTier.navigation,
    GlassSurfaceTier.modal,
    GlassSurfaceTier.globalPanel,
  };

  static bool allowsBlur(GlassSurfaceTier tier) =>
      blurEnabled && blurEligible.contains(tier);

  static const double maxBlurSigma = 16.0;

  static double blurFor(GlassSurfaceTier tier) =>
      allowsBlur(tier) ? maxBlurSigma : 0;
}
