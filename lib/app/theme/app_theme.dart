import 'package:fluent_ui/fluent_ui.dart';

enum AppLightThemeVariant { warm, white }

enum AppDarkThemeVariant { slate, black }

const Color kAppWarmLightScaffold = Color(0xFFF3F1EC);
const Color kAppWhiteLightScaffold = Color(0xFFF2F4F7);
const Color kAppDarkScaffold = Color(0xFF14181E);
const Color kAppBlackScaffold = Color(0xFF050608);

FluentThemeData buildFluentTheme(
  Brightness brightness, {
  AppLightThemeVariant lightVariant = AppLightThemeVariant.warm,
  AppDarkThemeVariant darkVariant = AppDarkThemeVariant.slate,
}) {
  final accent = AccentColor.swatch(const <String, Color>{
    'darkest': Color(0xFF0B2030),
    'darker': Color(0xFF12344D),
    'dark': Color(0xFF184A6C),
    'normal': Color(0xFF22638F),
    'light': Color(0xFF4B88B3),
    'lighter': Color(0xFF7AAFD0),
    'lightest': Color(0xFFC2D8E8),
  });

  final isLight = brightness == Brightness.light;
  final useWhite = isLight && lightVariant == AppLightThemeVariant.white;
  final useBlack = !isLight && darkVariant == AppDarkThemeVariant.black;

  return FluentThemeData(
    brightness: brightness,
    accentColor: accent,
    visualDensity: VisualDensity.standard,
    inactiveBackgroundColor: isLight
        ? (useWhite ? const Color(0xFFE3E7ED) : const Color(0xFFE3DED4))
        : useBlack
        ? const Color(0xFF0D1014)
        : const Color(0xFF1B212A),
    scaffoldBackgroundColor: isLight
        ? (useWhite ? kAppWhiteLightScaffold : kAppWarmLightScaffold)
        : useBlack
        ? kAppBlackScaffold
        : kAppDarkScaffold,
    acrylicBackgroundColor: isLight
        ? (useWhite ? const Color(0xFFF7F9FC) : const Color(0xFFF6F4EF))
        : useBlack
        ? const Color(0xFF090B0F)
        : const Color(0xFF171B22),
    micaBackgroundColor: isLight
        ? (useWhite ? const Color(0xFFFBFCFE) : const Color(0xFFFBFAF7))
        : useBlack
        ? const Color(0xFF0A0D11)
        : const Color(0xFF191E25),
    menuColor: isLight
        ? (useWhite ? const Color(0xFFFFFFFF) : const Color(0xFFFDFCFA))
        : useBlack
        ? const Color(0xFF0B0E12)
        : const Color(0xFF1B2028),
    cardColor: isLight
        ? (useWhite ? const Color(0xFFFDFEFF) : const Color(0xFFFFFFFF))
        : useBlack
        ? const Color(0xFF11141A)
        : const Color(0xFF202631),
    shadowColor: isLight
        ? (useWhite ? const Color(0x18070A0D) : const Color(0x22070A0D))
        : useBlack
        ? const Color(0xAA000000)
        : const Color(0x66000000),
  );
}
