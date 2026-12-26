import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'appearance.dart';
import 'router.dart';
import 'text_size.dart';
import 'theme/app_colors.dart';
import 'theme/app_theme.dart';

class ArangCadaApp extends ConsumerStatefulWidget {
  const ArangCadaApp({super.key});

  @override
  ConsumerState<ArangCadaApp> createState() => _ArangCadaAppState();
}

class _ArangCadaAppState extends ConsumerState<ArangCadaApp>
    with WidgetsBindingObserver {
  static SystemUiOverlayStyle get _systemOverlayStyle {
    final icons = AppColors.dark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: icons,
      systemNavigationBarContrastEnforced: false,
    );
  }

  bool get _wantsDark => ref
      .read(appearanceProvider)
      .isDark(WidgetsBinding.instance.platformDispatcher.platformBrightness);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppColors.dark = _wantsDark;
    ref.listenManual(appearanceProvider, (_, _) => _applyAppearance());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() => _applyAppearance();

  /// AppColors is not something a widget listens to, so every widget is built
  /// again. It happens only on this change, and nobody loses their place.
  void _applyAppearance() {
    if (!mounted || AppColors.dark == _wantsDark) return;
    AppColors.dark = _wantsDark;
    setState(() {});
    void again(Element element) {
      element.markNeedsBuild();
      element.visitChildren(again);
    }

    (context as Element).visitChildren(again);
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _systemOverlayStyle,
      child: MaterialApp.router(
        title: 'ArangCada',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.current,
        routerConfig: ref.watch(appRouterProvider),
        builder: (context, child) {
          // Respect the system text-scale setting (accessibility requires
          // this stays adjustable) but clamp its upper end so a large-text
          // setting cannot overflow the app's fixed-height pill buttons and
          // 48 px minimum tap targets. 1.3x still reads noticeably larger.
          // The person's own choice in Settings is applied within that.
          final clampedScaler = ref
              .watch(textSizeProvider)
              .applyTo(MediaQuery.textScalerOf(context));
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: _systemOverlayStyle,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: clampedScaler),
              child: child!,
            ),
          );
        },
      ),
    );
  }
}
