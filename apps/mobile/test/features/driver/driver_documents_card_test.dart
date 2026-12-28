import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/driver_documents_repository.dart';
import 'package:arangcada/features/driver/driver_documents_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _today = DateTime(2026, 12, 26, 14);

DriverDocument _doc(String type, String status, {int? days, String? reason}) =>
    DriverDocument(
      id: type,
      type: type,
      status: status,
      rejectionReason: reason,
      expiresOn: days == null
          ? null
          : DateTime(2026, 12, 26).add(Duration(days: days)),
    );

DriverRecords _records(List<DriverDocument> documents) =>
    DriverRecords(status: 'pending_review', documents: documents);

List<DriverDocument> _approvedExcept(List<DriverDocument> changed) => [
  for (final type in DriverDocument.required)
    changed.where((d) => d.type == type).firstOrNull ?? _doc(type, 'approved'),
];

void main() {
  test('the most pressing step comes first', () {
    PaperworkStep? step(List<DriverDocument> documents) =>
        _records(documents).nextStep(_today)?.step;

    expect(_records([]).nextStep(_today)?.count, 4);
    expect(step([]), PaperworkStep.toSend);
    expect(step(_approvedExcept([])), isNull);
    expect(
      step(_approvedExcept([_doc('or_cr', 'pending')])),
      PaperworkStep.waiting,
    );
    expect(
      step([_doc('or_cr', 'rejected', reason: 'Blurry')]),
      PaperworkStep.sentBack,
    );
    expect(
      step(_approvedExcept([_doc('drivers_license', 'approved', days: 0)])),
      PaperworkStep.expiring,
      reason: 'a licence is good through its last day',
    );
    expect(
      step(_approvedExcept([_doc('drivers_license', 'approved', days: -1)])),
      PaperworkStep.expired,
    );
    expect(
      step(_approvedExcept([_doc('drivers_license', 'approved', days: 31)])),
      isNull,
    );
  });

  test('an optional document never asks for anything', () {
    expect(
      _records([
        ..._approvedExcept([]),
        _doc('vehicle_photo', 'rejected', reason: 'Dark'),
      ]).nextStep(_today),
      isNull,
    );
  });

  Future<void> show(WidgetTester tester, DriverRecords? records) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [
            driverRecordsProvider.overrideWith((ref) async => records),
          ],
          child: const MaterialApp(home: Scaffold(body: DriverDocumentsCard())),
        ),
      );

  testWidgets('older servers direct missing paperwork to the office', (
    tester,
  ) async {
    await show(
      tester,
      const DriverRecords(
        status: 'pending_review',
        documents: [],
        uploadsAvailable: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Upload documents'), findsNothing);
    expect(find.text('See documents'), findsOneWidget);
    expect(find.textContaining('LGU/TODA office'), findsOneWidget);
  });

  testWidgets('a new driver is asked to upload', (tester) async {
    await show(tester, _records([]));
    await tester.pumpAndSettle();
    expect(find.text('Upload your documents now'), findsOneWidget);
    expect(find.textContaining('4 of 4 still to send'), findsOneWidget);
  });

  testWidgets('a document sent back shows the reason', (tester) async {
    await show(
      tester,
      _records([_doc('or_cr', 'rejected', reason: 'The plate is cut off')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('The plate is cut off'), findsOneWidget);
  });

  testWidgets('nothing to do takes no room', (tester) async {
    await show(tester, _records(_approvedExcept([])));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(DriverDocumentsCard)).height, 0);
  });
}
