import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/app_providers.dart';
import '../features/settings/domain/models/app_settings.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';

class ReadPdfApp extends ConsumerWidget {
  const ReadPdfApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeService = ref.watch(themeServiceProvider);
    final router = ref.watch(appRouterProvider);
    final themePreference = themeService.themePreference;
    final lightVariant =
        themeService.usesWhiteTheme ||
            themePreference == AppThemePreference.system
        ? AppLightThemeVariant.white
        : AppLightThemeVariant.warm;
    final darkVariant = themeService.usesBlackTheme
        ? AppDarkThemeVariant.black
        : AppDarkThemeVariant.slate;

    return FluentApp.router(
      debugShowCheckedModeBanner: false,
      title: 'PDFReadr',
      themeMode: themeService.themeMode,
      theme: buildFluentTheme(Brightness.light, lightVariant: lightVariant),
      darkTheme: buildFluentTheme(Brightness.dark, darkVariant: darkVariant),
      routerConfig: router,
      locale: themeService.locale,
      supportedLocales: const [Locale('en'), Locale('he')],
      localizationsDelegates: FluentLocalizations.localizationsDelegates,
      builder: (context, child) {
        final locale = Localizations.localeOf(context);
        final direction = locale.languageCode == 'he'
            ? TextDirection.rtl
            : TextDirection.ltr;

        return Directionality(
          textDirection: direction,
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
