import 'dart:async';

import 'package:arangcada/app/text_size.dart';
import 'package:arangcada/app/theme/app_colors.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/features/profile/profile_detail_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DemoState state;
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> calls;
  bool? allowed;
  var opens = true;
  var fail = false;
  Completer<bool>? pendingOpen;

  setUp(() {
    // Tall enough to hold the whole page; the list builds only what shows.
    final view = binding.platformDispatcher.views.first;
    view.physicalSize = const Size(800, 1400) * view.devicePixelRatio;
    addTearDown(view.resetPhysicalSize);
    state = DemoState();
    calls = [];
    allowed = true;
    opens = true;
    fail = false;
    pendingOpen = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      if (fail) throw PlatformException(code: 'unavailable');
      return switch (call.method) {
        'areNotificationsEnabled' => allowed,
        'openAppNotificationSettings' =>
          pendingOpen == null ? opens : pendingOpen!.future,
        _ => throw StateError('Unexpected notification method ${call.method}'),
      };
    });
  });

  tearDown(() {
    state.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  Widget harness() => ProviderScope(
    overrides: [demoStateProvider.overrideWithValue(state)],
    child: const MaterialApp(home: AppSettingsScreen()),
  );

  testWidgets('four discrete text size stops update the preference', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      final finder = find.byType(Slider);
      final container = ProviderScope.containerOf(tester.element(finder));
      Slider slider() => tester.widget<Slider>(finder);
      expect(slider().divisions, 3);
      expect(slider().min, 0);
      expect(slider().max, 3);
      expect(slider().value, 0);
      expect(slider().semanticFormatterCallback!(0), 'Regular');
      SemanticsData sliderData() {
        SemanticsData? result;
        void visit(SemanticsNode node) {
          final data = node.getSemanticsData();
          if (data.hasAction(SemanticsAction.increase) &&
              data.hasAction(SemanticsAction.decrease)) {
            result = data;
          }
          node.visitChildren((child) {
            visit(child);
            return true;
          });
        }

        visit(tester.getSemantics(finder));
        return result!;
      }

      final data = sliderData();
      expect(data.value, 'Regular');
      expect(data.hasAction(SemanticsAction.increase), isTrue);
      expect(find.text('Regular'), findsOneWidget);
      final track = tester.getRect(finder).deflate(24);
      for (final size in TextSize.values) {
        await tester.tapAt(
          Offset(track.left + track.width * size.index / 3, track.center.dy),
        );
        await tester.pumpAndSettle();
        expect(container.read(textSizeProvider), size);
        expect(slider().value, size.index.toDouble());
      }
      expect(slider().semanticFormatterCallback!(3), 'Regular +++');
      final largest = sliderData();
      expect(largest.value, 'Regular +++');
      expect(largest.hasAction(SemanticsAction.decrease), isTrue);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'text size slider responds to keyboard and max-size phone layout is safe in dark mode',
    (tester) async {
      AppColors.dark = true;
      addTearDown(() => AppColors.dark = false);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [demoStateProvider.overrideWithValue(state)],
          child: MaterialApp(
            theme: AppTheme.current,
            home: const AppSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final finder = find.byType(Slider);
      await tester.ensureVisible(finder);
      final slider = tester.widget<Slider>(finder);
      slider.focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(finder));
      expect(container.read(textSizeProvider), TextSize.regularPlus);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(container.read(textSizeProvider), TextSize.normal);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('offers account deletion instead of clearing local data', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Delete account'), 200);
    expect(find.text('Delete account'), findsOneWidget);
    expect(find.text('Clear Local Data'), findsNothing);
  });

  testWidgets(
    'opens Android settings instead of storing ineffective switches',
    (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.byType(SwitchListTile), findsNothing);
      expect(find.textContaining('Allowed by Android'), findsOneWidget);
      await tester.tap(find.text('Notification settings'));
      await tester.pumpAndSettle();
      expect(calls, ['areNotificationsEnabled', 'openAppNotificationSettings']);
    },
  );

  testWidgets(
    'permission status refreshes when returning from Android settings',
    (tester) async {
      allowed = false;
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.textContaining('Blocked by Android'), findsOneWidget);
      await tester.tap(find.text('Notification settings'));
      await tester.pumpAndSettle();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      allowed = true;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('Allowed by Android'), findsOneWidget);
      expect(
        calls.where((method) => method == 'areNotificationsEnabled'),
        hasLength(2),
      );
    },
  );

  testWidgets('a failed settings launch can be retried', (tester) async {
    opens = false;
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notification settings'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not open notification settings'),
      findsOneWidget,
    );
    opens = true;
    await tester.tap(find.text('Notification settings'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not open notification settings'),
      findsNothing,
    );
    expect(
      calls.where((method) => method == 'openAppNotificationSettings'),
      hasLength(2),
    );
  });

  testWidgets('platform failures show an unknown status and a usable error', (
    tester,
  ) async {
    fail = true;
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Permission status unavailable'),
      findsOneWidget,
    );
    await tester.tap(find.text('Notification settings'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not open notification settings'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown permission is not presented as allowed', (tester) async {
    allowed = null;
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Permission status unavailable'),
      findsOneWidget,
    );
    expect(find.textContaining('Allowed by Android'), findsNothing);
  });

  testWidgets(
    'unsupported platforms do not call Android',
    (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(
        find.text('Push notifications are available in the Android app.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Notification settings'));
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('repeated taps do not launch twice and disposal is safe', (
    tester,
  ) async {
    pendingOpen = Completer<bool>();
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notification settings'));
    await tester.pump();
    await tester.tap(find.text('Notification settings'));
    await tester.pump();
    expect(
      calls.where((method) => method == 'openAppNotificationSettings'),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox());
    pendingOpen!.complete(true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
