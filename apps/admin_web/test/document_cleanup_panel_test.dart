import 'dart:async';

import 'package:arangcada_admin/screens/document_cleanup_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    Future<List<CleanupItem>> Function()? source,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [documentCleanupSourceProvider.overrideWithValue(source)],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: DocumentCleanupPanel()),
          ),
        ),
      ),
    );
  }

  testWidgets('loading, then the waiting and failed files', (tester) async {
    final answer = Completer<List<CleanupItem>>();
    await show(tester, () => answer.future);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    answer.complete([
      CleanupItem(
        documentType: 'or_cr',
        queuedAt: DateTime(2026, 12, 28),
        attempts: 0,
      ),
      CleanupItem(
        documentType: 'drivers_license',
        queuedAt: DateTime(2026, 12, 27),
        attempts: 3,
        lastError: 'Storage: 503',
      ),
    ]);
    await tester.pump();
    expect(find.text('2 waiting · 1 failed'), findsOneWidget);
    expect(find.text('or cr'), findsOneWidget);
    expect(
      find.textContaining('Not deleted after 3 tries (Storage: 503)'),
      findsOneWidget,
    );
  });

  testWidgets('an empty queue says so', (tester) async {
    await show(tester, () async => []);
    await tester.pump();
    expect(find.text('No files are waiting.'), findsOneWidget);
  });

  testWidgets('a failed read offers Retry, which reads again', (tester) async {
    var reads = 0;
    await show(tester, () async {
      reads++;
      if (reads == 1) throw Exception('offline');
      return [];
    });
    await tester.pump();
    expect(find.text('The clean-up list could not be loaded.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(reads, 2);
    expect(find.text('No files are waiting.'), findsOneWidget);
  });

  testWidgets('without a connection nothing is read', (tester) async {
    await show(tester, null);
    await tester.pump();
    expect(find.text('Not connected.'), findsOneWidget);
  });
}
