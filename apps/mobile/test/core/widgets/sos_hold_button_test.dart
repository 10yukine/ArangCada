import 'dart:async';

import 'package:arangcada/core/widgets/sos_hold_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A real scroll recognizer competes with the safety hold, not just a
  // static button. The initial pointer must own that gesture in both axes.
  for (final delta in [
    const Offset(25, 0),
    const Offset(40, 0),
    const Offset(0, 20),
  ]) {
    testWidgets('scrollable SOS holds through movement $delta', (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      var opens = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              controller: scroll,
              children: [
                const SizedBox(height: 100),
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: SosHoldButton(onCompleted: () => opens++),
                ),
                const SizedBox(height: 1600),
              ],
            ),
          ),
        ),
      );
      scroll.jumpTo(50);
      await tester.pump();
      final target = find.byKey(const Key('sos-hold-target'));
      final original = tester.getRect(target);
      final finger = await tester.startGesture(original.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(delta / 4);
        await tester.pump(const Duration(milliseconds: 600));
        expect(scroll.offset, 50);
        expect(tester.getRect(target), original);
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(opens, 0);
      await tester.pump(const Duration(milliseconds: 300));
      await finger.up();
      await tester.pumpAndSettle();
      expect(opens, 1);
    });
  }

  testWidgets('a second finger anywhere cancels the SOS hold', (tester) async {
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: SosHoldButton(onCompleted: () => opens++),
            ),
          ),
        ),
      ),
    );
    final target = find.byKey(const Key('sos-hold-target'));
    final finger = await tester.startGesture(
      tester.getCenter(target),
      pointer: 1,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2900));
    final second = await tester.startGesture(const Offset(10, 10), pointer: 2);
    await tester.pump(const Duration(seconds: 4));
    await finger.up();
    await second.up();
    await tester.pumpAndSettle();
    expect(opens, 0);
  });
  testWidgets('SOS label fits a 320 px phone with trip-screen spacing', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final scale in [1.0, 1.3, 2.0]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SosHoldButton(onCompleted: () {}),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final target = find.byKey(const Key('sos-hold-target'));
      expect(target.hitTestable(), findsOneWidget);
      expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('sos-hold-target'))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1500));
      expect(tester.takeException(), isNull);
      await gesture.up();
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'SOS uses a full-button hold fill and completes after 3 seconds',
    (tester) async {
      var completions = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: SosHoldButton(onCompleted: () => completions++),
              ),
            ),
          ),
        ),
      );

      expect(
        tester.getSize(find.byKey(const Key('sos-hold-target'))).height,
        48,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);

      var gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('sos-hold-target'))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1500));
      final halfFill = tester.widget<FractionallySizedBox>(
        find.byKey(const Key('sos-button-fill')),
      );
      expect(halfFill.widthFactor, closeTo(0.5, 0.05));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(completions, 0);

      gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('sos-hold-target'))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 3001));
      await tester.pump();
      expect(completions, 1);
      await gesture.up();
      await tester.pump();
    },
  );

  testWidgets(
    'keyboard opens the report without a hold, but cannot send until confirmed',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        var submissions = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: SosHoldButton(
                    onCompleted: () => showSafetyReportFlow(
                      context: context,
                      driver: false,
                      onSubmit: () async => submissions++,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        final alternative = find.bySemanticsLabel('SOS, hold for 3 seconds');
        expect(alternative, findsOneWidget);
        final data = tester.getSemantics(alternative).getSemanticsData();
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(data.label, contains('SOS'));

        // The alternative is a native keyboard-focusable control as well.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Send emergency report?'), findsOneWidget);
        expect(submissions, 0);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Record safety report'),
              )
              .onPressed,
          isNull,
        );
        final cancel = find.text('Cancel — I’m safe');
        await tester.ensureVisible(cancel);
        await tester.pumpAndSettle();
        expect(cancel.hitTestable(), findsOneWidget);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(find.text('Send emergency report?'), findsNothing);
        expect(submissions, 0);

        final node = tester.getSemantics(alternative);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await tester.pumpAndSettle();
        expect(submissions, 0);
        final reason = find.text('Unsafe driving');
        await tester.ensureVisible(reason);
        await tester.pumpAndSettle();
        expect(reason.hitTestable(), findsOneWidget);
        await tester.tap(reason);
        await tester.pump();
        final submit = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Record safety report'),
        );
        submit.onPressed!();
        submit
            .onPressed!(); // Same frame; must not dismiss an underlying route.
        await tester.pumpAndSettle();
        expect(submissions, 1);
        expect(find.text('Safety report recorded'), findsOneWidget);
        await tester.tap(find.text('Back to trip'));
        await tester.pumpAndSettle();
        expect(alternative, findsOneWidget);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('reduced animations cannot shorten the three second hold', (
    tester,
  ) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SosHoldButton(
            onCompleted: () {
              opens++;
            },
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('sos-hold-target'))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2900));
    expect(opens, 0);
    await tester.pump(const Duration(milliseconds: 110));
    await finger.up();
    expect(opens, 1);
  });

  testWidgets('leaving the foreground cancels an unfinished hold', (
    tester,
  ) async {
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SosHoldButton(
            onCompleted: () {
              opens++;
            },
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('sos-hold-target'))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2400));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await finger.up();
    expect(opens, 0);
  });

  testWidgets('screen reader activation opens the review without a hold', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SosHoldButton(
              onCompleted: () {
                opened++;
              },
            ),
          ),
        ),
      );
      final node = tester.getSemantics(
        find.bySemanticsLabel('SOS, hold for 3 seconds'),
      );
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(opened, 1);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'driver safety choices and confirmation remain usable at 200% text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? reasonSubmitted;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: SosHoldButton(
                  onCompleted: () => showSafetyReportFlow(
                    context: context,
                    driver: true,
                    connected: true,
                    onSubmit: () async {},
                    onSubmitReason: (reason) async {
                      reasonSubmitted = reason;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('sos-hold-target'))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 3100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('Report passenger issue?'), findsOneWidget);
      expect(reasonSubmitted, isNull);
      final reason = find.text('Damaging tricycle or property');
      await tester.ensureVisible(reason);
      await tester.pumpAndSettle();
      expect(reason.hitTestable(), findsOneWidget);
      await tester.tap(reason);
      await tester.pump();
      final submit = find.text('Send safety report');
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      expect(submit.hitTestable(), findsOneWidget);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(reasonSubmitted, 'Damaging tricycle or property');
      expect(find.text('Administrators notified'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('hold and alternate activation share a single pending flow', (
    tester,
  ) async {
    var completions = 0;
    final pending = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SosHoldButton(
              onCompleted: () async {
                completions++;
                await pending.future;
              },
            ),
          ),
        ),
      ),
    );
    final alternate = find.bySemanticsLabel('SOS, hold for 3 seconds');
    final node = tester.getSemantics(alternate);
    void action() => node.owner!.performAction(node.id, SemanticsAction.tap);
    action();
    action();
    await tester.pump();
    expect(completions, 1);
    expect(
      tester
          .getSemantics(alternate)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isFalse,
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('sos-hold-target'))),
    );
    await tester.pump(const Duration(milliseconds: 3100));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(completions, 1);
    pending.complete();
    await tester.pumpAndSettle();
    expect(
      tester
          .getSemantics(alternate)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
    );
  });

  testWidgets('safety report requires a reason before recording', (
    tester,
  ) async {
    var submissions = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showSafetyReportFlow(
                context: context,
                driver: false,
                onSubmit: () async => submissions++,
              ),
              child: const Text('Open report'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open report'));
    await tester.pumpAndSettle();

    FilledButton submit = tester.widget(
      find.widgetWithText(FilledButton, 'Record safety report'),
    );
    expect(submit.onPressed, isNull);

    await tester.tap(find.text('Unsafe driving'));
    await tester.pump();
    submit = tester.widget(
      find.widgetWithText(FilledButton, 'Record safety report'),
    );
    expect(submit.onPressed, isNotNull);

    await tester.tap(find.text('Record safety report'));
    await tester.pumpAndSettle();

    expect(submissions, 1);
    expect(find.text('Safety report recorded'), findsOneWidget);
  });

  testWidgets('SOS handles an unavailable trip after its launcher leaves', (
    tester,
  ) async {
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (context, show, _) => show
                ? Builder(
                    builder: (launcher) => TextButton(
                      onPressed: () => showSafetyReportFlow(
                        context: launcher,
                        driver: true,
                        connected: true,
                        onSubmit: () async =>
                            fail('live reports must not use demo storage'),
                        onSubmitReason: (reason) async {
                          calls++;
                          throw StateError('trip unavailable');
                        },
                      ),
                      child: const Text('Report'),
                    ),
                  )
                : const Text('Dashboard'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other emergency'));
    visible.value = false;
    await tester.pumpAndSettle();
    final submit = find.text('Send safety report');
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Safety report not sent'), findsOneWidget);
    expect(find.textContaining('911'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a lost receipt needs an explicit retry with the original reason',
    (tester) async {
      final reasons = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSafetyReportFlow(
                  context: context,
                  driver: false,
                  connected: true,
                  onSubmit: () async => fail('unexpected demo report'),
                  onSubmitReason: (reason) async {
                    reasons.add(reason);
                    if (reasons.length == 1) throw TimeoutException('offline');
                  },
                ),
                child: const Text('Report'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Report'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unsafe driving'));
      await tester.pump();
      await tester.tap(find.text('Send safety report'));
      await tester.pumpAndSettle();
      expect(find.text('Delivery not confirmed'), findsOneWidget);
      expect(find.text('Administrators notified'), findsNothing);
      expect(reasons, ['Unsafe driving']);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(reasons, ['Unsafe driving', 'Unsafe driving']);
      expect(find.text('Administrators notified'), findsOneWidget);
    },
  );

  testWidgets('connected SOS forwards its selected reason to administrators', (
    tester,
  ) async {
    String? submittedReason;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showSafetyReportFlow(
                context: context,
                driver: false,
                connected: true,
                onSubmit: () async {},
                onSubmitReason: (reason) async => submittedReason = reason,
              ),
              child: const Text('Open live report'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open live report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wrong route'));
    await tester.pump();
    await tester.tap(find.text('Send safety report'));
    await tester.pumpAndSettle();

    expect(submittedReason, 'Wrong route');
    expect(find.text('Administrators notified'), findsOneWidget);
    expect(
      find.textContaining('Police or emergency services were not contacted'),
      findsOneWidget,
    );
  });
}
