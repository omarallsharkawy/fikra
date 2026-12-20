import 'package:flutter/material.dart';

/// Warm Editorial Paper (Light) & Espresso Ink (Dark) semantic tokens.
@immutable
class RdColors extends ThemeExtension<RdColors> {
  const RdColors(this.dark);
  final bool dark;
  Color get page => Color(dark ? 0xff100f0d : 0xffefece5);
  Color get bg => Color(dark ? 0xff171513 : 0xfff7f5f0);
  Color get surface => Color(dark ? 0xff1f1d1a : 0xffffffff);
  Color get surface2 => Color(dark ? 0xff26231e : 0xffefece4);
  Color get text => Color(dark ? 0xfff3f0e8 : 0xff1a1916);
  Color get muted => Color(dark ? 0xff9e978b : 0xff5f5a51);
  Color get line => Color(dark ? 0xff3d3932 : 0xffe6e0d4);
  Color get edgeLine => Color(dark ? 0xff565047 : 0xffcdc6b8);
  Color get googleBorder => Color(dark ? 0xff4a453d : 0xffd5cfc3);
  // Primary olive accent (WCAG AA: #FFFFFF on #4E7A1E = 5.07:1; #171513 on #88B84E = 8.2:1).
  Color get lime => Color(dark ? 0xff88b84e : 0xff4e7a1e);
  Color get limeBright => Color(dark ? 0xffa8d84e : 0xff4e7a1e);
  Color get onLime => Color(dark ? 0xff171513 : 0xffffffff);
  // Warm amber AI / voice accent (#9A5612 on #FFFFFF = 5.3:1; #D9944A on #1F1D1A = 6.4:1).
  Color get purple => Color(dark ? 0xffd9944a : 0xff9a5612);
  Color get purpleSoft => Color(dark ? 0x26d9944a : 0x1a9a5612);
  Color get blue => Color(dark ? 0xff7aaad6 : 0xff2b5b84);
  // Warm crimson error token (#9E2118 on redSoft/surface >= 5.7:1; #F2847C on dark >= 5.3:1).
  Color get red => Color(dark ? 0xfff2847c : 0xff9e2118);
  Color get redSoft => Color(dark ? 0x21f2847c : 0x149e2118);
  Color get added => Color(dark ? 0x3385c169 : 0x244e7a1e);
  Color get removed => Color(dark ? 0x33f2847c : 0x209e2118);
  Color get orange => Color(dark ? 0xffd9944a : 0xff9a5612);
  Color get green => Color(dark ? 0xff85c169 : 0xff2f6e23);
  @override
  RdColors copyWith({bool? dark}) => RdColors(dark ?? this.dark);
  @override
  RdColors lerp(covariant RdColors? other, double t) => t < .5 ? this : other ?? this;
}

extension RedesignTheme on BuildContext {
  RdColors get rd => Theme.of(this).extension<RdColors>() ?? RdColors(Theme.of(this).brightness == Brightness.dark);
}

abstract final class RdTokens {
  static const gutter = 16.0, cardPadding = 14.0, cardRadius = 18.0, fieldRadius = 14.0;
  static const buttonHeight = 48.0, fieldHeight = 52.0, hitTarget = 44.0;
  static const sheetMotion = Duration(milliseconds: 200);
  static const undoWindow = Duration(seconds: 5);
  // Use Inter for Latin and Noto Sans Arabic (+ IBM Plex fallback) for Arabic glyphs.
  static const family = 'Inter';
  static const fallbacks = ['NotoSansArabic', 'IBMPlexSansArabic', 'Noto Color Emoji'];
  static TextStyle style(
    BuildContext c, {
    double size = 15,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double height = 1.6,
  }) => TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallbacks,
    fontSize: size,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
    fontWeight: weight,
    height: height,
    color: color ?? c.rd.text,
  );
}
