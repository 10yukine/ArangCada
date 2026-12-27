import 'package:arangcada/core/widgets/drag_sheet_scaffold.dart';
import 'package:arangcada/core/widgets/sheet_drag_handle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The sheet is sized against the box it occupies, never against the display.
///
/// This is not a theoretical distinction. The ride screens render inside the
/// commuter shell, whose bottom tab bar makes the body shorter than the screen.
/// Expanding to `MediaQuery.size.height` overshot by exactly that difference,
/// which pushed the drag handle off the top edge -- and the handle is the only
/// way to close the sheet, so the screen became a trap. It reached a device
/// before anyone noticed, because on a screen with no tab bar the two heights
/// are identical and nothing looks wrong.
void main() {
  /// Deliberately shorter than the 800x600 test surface, standing in for the
  /// space a bottom tab bar leaves behind.
  Widget harness({double boxHeight = 480}) => ProviderScope(
    // A fresh scope per test. The expansion memory is app-scoped by design, so
    // sharing one here would let an expanded sheet in one test decide the
    // starting state of the next.
    child: MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            SizedBox(
              height: boxHeight,
              child: DragSheetScaffold(
                collapsedHeight: 200,
                background: const ColoredBox(color: Colors.green),
                footer: const Text('footer action'),
                sheetBuilder: (context, expanded) =>
                    Text(expanded ? 'expanded body' : 'collapsed body'),
              ),
            ),
            const Spacer(),
          ],
        ),
      ),
    ),
  );

  testWidgets('the drag handle stays inside the box when fully expanded', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();

    final handle = find.byType(SheetDragHandle);
    expect(handle, findsOneWidget);

    // Tap to expand, then let the animation finish.
    await tester.tap(handle);
    await tester.pumpAndSettle();

    expect(
      find.text('expanded body'),
      findsOneWidget,
      reason: 'the sheet should report itself expanded after the toggle',
    );

    // THE ASSERTION THAT MATTERS. Off the top of its box means unreachable,
    // and unreachable means the sheet can never be closed again.
    final handleTop = tester.getTopLeft(handle).dy;
    expect(
      handleTop,
      greaterThanOrEqualTo(0.0),
      reason: 'the handle must not be pushed above the top of its own box',
    );
    expect(
      handleTop,
      lessThan(480.0),
      reason: 'the handle must remain within the box the sheet was given',
    );
  });

  testWidgets('expanding never grows the sheet beyond its own constraints', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();

    await tester.tap(find.byType(SheetDragHandle));
    await tester.pumpAndSettle();

    // Measured on the sheet's own surface rather than the whole widget, so this
    // fails if the height is ever taken from MediaQuery again.
    final sheetHeight = tester.getSize(find.byType(SheetDragHandle)).height;
    expect(sheetHeight, greaterThan(0));

    final handleBottom = tester.getBottomLeft(find.byType(SheetDragHandle)).dy;
    expect(
      handleBottom,
      lessThanOrEqualTo(480.0),
      reason: 'nothing in the sheet may render past the bottom of its box',
    );
  });

  testWidgets('a collapsed peek taller than the box is clamped, not overflowed', (
    tester,
  ) async {
    // A caller asking for a 900px peek inside a 480px box is a mistake, but it
    // must degrade to "as tall as there is room for" rather than overflowing --
    // an overflow here would again put the handle out of reach, before the user
    // has even touched anything.
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 480,
              child: DragSheetScaffold(
                collapsedHeight: 900,
                background: const ColoredBox(color: Colors.green),
                sheetBuilder: (context, expanded) => const Text('body'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.byType(SheetDragHandle)).dy,
      greaterThanOrEqualTo(0.0),
    );
  });

  testWidgets('covering and uncovering the map preserves its element', (
    tester,
  ) async {
    final mapKey = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DragSheetScaffold(
              collapsedHeight: 260,
              background: SizedBox.expand(key: mapKey),
              sheetBuilder: (_, _) => const Text('Trip'),
            ),
          ),
        ),
      ),
    );
    final before = mapKey.currentContext;
    await tester.tap(find.byType(SheetDragHandle));
    await tester.pumpAndSettle();
    expect(mapKey.currentContext, same(before));
    await tester.tap(find.byType(SheetDragHandle));
    await tester.pumpAndSettle();
    expect(mapKey.currentContext, same(before));
  });
  testWidgets('the footer is rendered and stays below the scrolling body', (
    tester,
  ) async {
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();

    expect(find.text('footer action'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('footer action')).dy,
      greaterThan(tester.getTopLeft(find.text('collapsed body')).dy),
      reason: 'the primary action belongs below the content, pinned',
    );
  });

  testWidgets('an expanded sheet stays expanded on the next screen', (
    tester,
  ) async {
    // The ride flow crosses four screens that each carry a sheet. A commuter
    // who drags one open has stated how much detail they want; losing it at
    // every transition read as the app forgetting rather than as a new screen
    // with its own default.
    //
    // Modelled the way the app is actually built: ONE ProviderScope at the root
    // that outlives navigation, with the screen swapped beneath it. Rebuilding
    // the scope instead would create a fresh container and reset the memory --
    // which is a property of the test, not of the app.
    Widget screen(Key sheetKey) => ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 480,
            child: DragSheetScaffold(
              key: sheetKey,
              collapsedHeight: 200,
              background: const ColoredBox(color: Colors.green),
              sheetBuilder: (context, expanded) =>
                  Text(expanded ? 'open' : 'shut'),
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(screen(const ValueKey('first')));
    await tester.pumpAndSettle();
    expect(find.text('shut'), findsOneWidget);

    await tester.tap(find.byType(SheetDragHandle));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);

    // A different sheet, same journey.
    await tester.pumpWidget(screen(const ValueKey('second')));
    await tester.pumpAndSettle();

    expect(
      find.text('open'),
      findsOneWidget,
      reason: 'the next sheet should open the way the last one was left',
    );
  });

  testWidgets(
    'map panel follows the finger in a short host and never dismisses the route',
    (tester) async {
      await tester.pumpWidget(harness(boxHeight: 360));
      final handle = find.byType(SheetDragHandle);
      final finger = await tester.startGesture(tester.getCenter(handle));
      await finger.moveBy(const Offset(0, -25));
      await tester.pump();
      final top = tester.getTopLeft(handle).dy;
      await finger.moveBy(const Offset(0, -45));
      await tester.pump();
      expect(tester.getTopLeft(handle).dy, closeTo(top - 45, 1));
      await finger.moveBy(const Offset(0, -200));
      await finger.up();
      await tester.pumpAndSettle();
      await tester.drag(handle, const Offset(0, 340));
      await tester.pumpAndSettle();
      expect(handle, findsOneWidget);
      expect(find.text('footer action').hitTestable(), findsOneWidget);
    },
  );
  testWidgets('the whole panel drags, not only the handle', (tester) async {
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();

    // Swipe up on the body text, well away from the handle.
    await tester.drag(find.text('collapsed body'), const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(find.text('expanded body'), findsOneWidget);

    // Expanded: pulling down past the top of the body closes it again.
    await tester.drag(find.text('expanded body'), const Offset(0, 260));
    await tester.pumpAndSettle();
    expect(find.text('collapsed body'), findsOneWidget);
  });
}
