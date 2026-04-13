import 'package:fluent_ui/fluent_ui.dart';

import '../../features/settings/domain/models/app_settings.dart';

class AppUiSpacing {
  static const EdgeInsets shellToolbarPadding = EdgeInsets.fromLTRB(8, 6, 8, 6);
  static const EdgeInsets compactPillPadding = EdgeInsets.symmetric(
    horizontal: 8,
    vertical: 6,
  );
  static const EdgeInsets paneHeaderPadding = EdgeInsets.fromLTRB(12, 8, 10, 8);
  static const EdgeInsets thumbnailTilePadding = EdgeInsets.all(8);
  static const EdgeInsets dialogContentPadding = EdgeInsets.all(12);
}

class AppUiColors {
  static const Color viewerLight = Color(0xFFF6F1E8);
  static const Color viewerWhite = Color(0xFFF7F8FA);
  static const Color viewerDark = Color(0xFF1C2129);
  static const Color viewerBlack = Color(0xFF050608);
  static const Color viewerDarkOverlay = Color(0xD91C2129);
  static const Color viewerBlackOverlay = Color(0xE6050608);
  static const Color viewerSepia = Color(0xFFF1E4C8);

  static bool usesBlackTheme(FluentThemeData theme) {
    final colorValue = theme.scaffoldBackgroundColor.toARGB32();
    final red = (colorValue >> 16) & 0xFF;
    final green = (colorValue >> 8) & 0xFF;
    final blue = colorValue & 0xFF;
    return theme.brightness == Brightness.dark &&
        red <= 8 &&
        green <= 9 &&
        blue <= 12;
  }

  static bool usesWhiteLightTheme(FluentThemeData theme) {
    return theme.brightness == Brightness.light &&
        theme.scaffoldBackgroundColor.toARGB32() ==
            const Color(0xFFF2F4F7).toARGB32();
  }

  static Color viewerBackgroundForPreference(
    ViewerBackgroundPreference preference,
    FluentThemeData theme,
  ) {
    return switch (preference) {
      ViewerBackgroundPreference.light => viewerLight,
      ViewerBackgroundPreference.white => viewerWhite,
      ViewerBackgroundPreference.dark => viewerDark,
      ViewerBackgroundPreference.black => viewerBlack,
      ViewerBackgroundPreference.sepia => viewerSepia,
      ViewerBackgroundPreference.system =>
        theme.brightness == Brightness.dark
            ? (usesBlackTheme(theme) ? viewerBlack : viewerDark)
            : (usesWhiteLightTheme(theme) ? viewerWhite : viewerLight),
    };
  }

  static Color shellSurface(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0xFFFCFCFD)
          : const Color(0xFFFBF9F4);
    }
    return usesBlackTheme(theme)
        ? const Color(0xFF0A0D11)
        : const Color(0xFF181D24);
  }

  static Color shellSurfaceAlt(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0xFFF3F4F6)
          : const Color(0xFFF4F1EA);
    }
    return usesBlackTheme(theme)
        ? const Color(0xFF11151B)
        : const Color(0xFF202631);
  }

  static Color shellBorder(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0x18222A33)
          : const Color(0x1E222A33);
    }
    return usesBlackTheme(theme)
        ? const Color(0x22FFFFFF)
        : const Color(0x1FFFFFFF);
  }

static Color shellToolBorder(FluentThemeData theme) {
  if (theme.brightness == Brightness.light) {
    return usesWhiteLightTheme(theme)
        ? const Color(0x12222A33) // was 0x18 → softer
        : const Color(0x16222A33); // was 0x1E → softer
  }
  return usesBlackTheme(theme)
      ? const Color(0x18FFFFFF) // was 0x22 → less bright
      : const Color(0x14FFFFFF); // was 0x1F → less bright
}
  static Color toolbarFill(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0xEEFFFFFF)
          : const Color(0xEEFDFCFA);
    }
    return usesBlackTheme(theme)
        ? const Color(0xE611151B)
        : const Color(0xE8212630);
  }

  static Color toolbarShadow(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return const Color(0x18070A0D);
    }
    return usesBlackTheme(theme)
        ? const Color(0x8A000000)
        : const Color(0x52000000);
  }

  static Color scrollRailFill(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0x12070A0D)
          : const Color(0x1A11161C);
    }
    return usesBlackTheme(theme)
        ? const Color(0x1FFFFFFF)
        : const Color(0x18000000);
  }

  static Color scrollRailStroke(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0x14FFFFFF)
          : const Color(0x26FFFFFF);
    }
    return usesBlackTheme(theme)
        ? const Color(0x40FFFFFF)
        : const Color(0x24FFFFFF);
  }

  static Color scrollThumbFill(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0xFFF0F2F4)
          : const Color(0xFFF6F2EB);
    }
    return usesBlackTheme(theme)
        ? const Color(0xFF131821)
        : const Color(0xFFEEF2F8);
  }

  static Color scrollThumbStroke(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0x18070A0D)
          : const Color(0x24070A0D);
    }
    return usesBlackTheme(theme)
        ? const Color(0x30FFFFFF)
        : const Color(0x30070A0D);
  }

  static Color scrollThumbText(FluentThemeData theme) {
    if (theme.brightness == Brightness.light) {
      return usesWhiteLightTheme(theme)
          ? const Color(0xFF20242A)
          : const Color(0xFF1A1F27);
    }
    return usesBlackTheme(theme)
        ? const Color(0xFFF6F8FC)
        : const Color(0xFF161B22);
  }

  static Color semanticErrorFill(FluentThemeData theme) {
    return theme.brightness == Brightness.light
        ? const Color(0x1FD65555)
        : const Color(0x2ADF5A5A);
  }

  static Color semanticErrorStroke(FluentThemeData theme) {
    return theme.brightness == Brightness.light
        ? const Color(0x66D65555)
        : const Color(0x88EB7373);
  }

  static Color semanticWarningFill(FluentThemeData theme) {
    return theme.brightness == Brightness.light
        ? const Color(0x20D18A16)
        : const Color(0x2ACB8A18);
  }

  static Color semanticWarningStroke(FluentThemeData theme) {
    return theme.brightness == Brightness.light
        ? const Color(0x66C68614)
        : const Color(0x88E0A84A);
  }
}
