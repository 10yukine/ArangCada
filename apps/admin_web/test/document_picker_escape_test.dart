import 'package:arangcada_admin/document_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Klaud's Chrome retest (Dec 27): Escape left the upload window open while
  // Cancel closed it. The Escape shortcut sat inside the window, but when it
  // opens, keyboard focus rests on the window's own focus scope, which is
  // above the shortcut, so the key never reached it.
  Future<Future<Object?>> open(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold(body: Text('console'));
          },
        ),
      ),
    );
    final picked = showWebDocumentPicker(context);
    await tester.pumpAndSettle();
    expect(find.text('Upload a PDF or photo'), findsOneWidget);
    return picked;
  }

  testWidgets('Escape closes the upload window as soon as it opens', (
    tester,
  ) async {
    final picked = await open(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Upload a PDF or photo'), findsNothing);
    expect(await picked, isNull);
  });

  testWidgets('Escape still closes it after focus moves to Cancel', (
    tester,
  ) async {
    final picked = await open(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Upload a PDF or photo'), findsNothing);
    expect(await picked, isNull);
  });

  testWidgets('a click on the dimmed page behind it does not close it', (
    tester,
  ) async {
    await open(tester);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(find.text('Upload a PDF or photo'), findsOneWidget);
  });
}
