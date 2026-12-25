import 'package:flutter_test/flutter_test.dart';
import 'package:archipelago/design_tokens.dart';

void main() {
  test('glass policy keeps blur off and never allows video/list tiers', () {
    expect(GlassPolicy.blurEnabled, isFalse);
    expect(GlassPolicy.allowsBlur(GlassSurfaceTier.navigation), isFalse);
    expect(GlassPolicy.allowsBlur(GlassSurfaceTier.videoOverlay), isFalse);
    expect(GlassPolicy.allowsBlur(GlassSurfaceTier.scrollingList), isFalse);
    expect(
      GlassPolicy.blurEligible,
      isNot(contains(GlassSurfaceTier.videoOverlay)),
    );
    expect(
      GlassPolicy.blurEligible,
      isNot(contains(GlassSurfaceTier.scrollingList)),
    );
  });

  test('layout tokens preserve the current bottom navigation dimensions', () {
    expect(AppLayout.navHeight, 58);
    expect(AppLayout.navBottomMargin, 8);
    expect(AppLayout.navIcon, 20);
    expect(AppLayout.navLabel, 12);
    expect(AppLayout.touchTarget, greaterThanOrEqualTo(44));
  });
}
