import 'package:arangcada/core/widgets/resizable_modal_sheet.dart';
import 'package:arangcada/core/widgets/sheet_drag_handle.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    bool reduced = false,
    double keyboard = 0,
    bool long = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(1.3),
            disableAnimations: reduced,
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('Open'),
              onPressed: () => showResizableSheet<void>(
                context: context,
                builder: (_) => Column(
                  children: [
                    const Text('Top'),
                    if (long) const SizedBox(height: 1100),
                    const Text('Last row'),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'handle follows finger in pixels, settles at full and minimum; extra pull dismisses',
    (tester) async {
      await open(tester);
      final h = find.byType(SheetDragHandle);
      final g = await tester.startGesture(tester.getCenter(h));
      await g.moveBy(const Offset(0, -24));
      await tester.pump();
      final top = tester.getTopLeft(h).dy;
      await g.moveBy(const Offset(0, -55));
      await tester.pump();
      expect(tester.getTopLeft(h).dy, closeTo(top - 55, 1));
      await g.moveBy(const Offset(0, -125));
      await g.up();
      await tester.pumpAndSettle();
      final expanded = tester.getTopLeft(h).dy;
      expect(expanded, closeTo(640 * .04, 2));
      await tester.drag(h, const Offset(0, 390));
      await tester.pumpAndSettle();
      expect(h, findsOneWidget);
      expect(tester.getTopLeft(h).dy, closeTo(640 * .68, 2));
      await tester.drag(h, const Offset(0, 110));
      await tester.pumpAndSettle();
      expect(h, findsNothing);
      expect(find.text('Open'), findsOneWidget);
    },
  );

  testWidgets(
    'overdrag at a detent has diminishing travel, then returns without dismissal',
    (tester) async {
      await open(tester);
      final h = find.byType(SheetDragHandle);
      await tester.drag(h, const Offset(0, 205));
      await tester.pumpAndSettle();
      final resting = tester.getTopLeft(h).dy;
      expect(resting, closeTo(640 * .68, 2));
      final finger = await tester.startGesture(tester.getCenter(h));
      await finger.moveBy(const Offset(0, 20));
      await tester.pump();
      await finger.moveBy(const Offset(0, 25));
      await tester.pump();
      final travel = tester.getTopLeft(h).dy - resting;
      expect(travel, inExclusiveRange(0, 12));
      await finger.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(h).dy, closeTo(resting, 1));
    },
  );

  testWidgets(
    'body grows first, scrolls at full extent and gives motion back at the top',
    (tester) async {
      await open(tester);
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
      final h = find.byType(SheetDragHandle);
      await tester.dragFrom(const Offset(140, 550), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(h).dy, closeTo(640 * .04, 2));
      await tester.dragFrom(const Offset(140, 550), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(100));
      await tester.dragFrom(const Offset(140, 160), const Offset(0, 450));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(140, 150), const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, closeTo(0, 1));
      expect(tester.getTopLeft(h).dy, greaterThan(640 * .04 + 5));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keyboard, large text and reduced motion keep the accessible toggle and last row reachable',
    (tester) async {
      await open(tester, reduced: true, keyboard: 230);
      final handle = find.bySemanticsLabel('Expand details');
      expect(handle, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.bySemanticsLabel('Collapse details'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.byType(DraggableScrollableSheet)).dy,
        closeTo(410, .001),
      );
      await tester.ensureVisible(find.text('Last row'));
      await tester.pump();
      expect(find.text('Last row').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'persistent panel cannot pop its route when pulled beyond minimum',
    (tester) async {
      var actions = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ResizableSheetPanel(
                resting: .52,
                minimum: .28,
                dismissible: false,
                tapRestToMin: true,
                builder: (_) => TextButton(
                  onPressed: () => actions++,
                  child: const Text('Safety action'),
                ),
              ),
            ),
          ),
        ),
      );
      final h = find.byType(SheetDragHandle);
      await tester.tap(h);
      await tester.pumpAndSettle();
      await tester.drag(h, const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(h, findsOneWidget);
      expect(actions, 0);
      await tester.tap(h);
      await tester.pumpAndSettle();
      expect(find.text('Safety action').hitTestable(), findsOneWidget);
    },
  );
}
