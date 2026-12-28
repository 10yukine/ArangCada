import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/app/theme/app_colors.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/driver_documents_repository.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/features/profile/driver_documents_screen.dart';
import 'package:arangcada/features/profile/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const _document = DriverDocument(
  id: 'doc-a',
  type: 'drivers_license',
  status: 'rejected',
  rejectionReason: 'Please supply a clearer photo',
);
const _records = DriverRecords(
  status: 'pending_review',
  toda: 'Test TODA',
  plateNumber: 'ABC123',
  documents: [_document],
);

class _Repository implements DriverDocumentsRepository {
  DriverRecords? records = _records;
  bool fail = false;
  bool timedOut = false;
  int loads = 0;
  bool imageFail = false;
  int imageRequests = 0;
  Completer<Uint8List>? imagePending;
  Completer<DriverRecords?>? pending;

  @override
  Future<DriverRecords?> load() async {
    loads++;
    if (timedOut) throw TimeoutException('transport');
    if (fail) throw StateError('private transport detail');
    return pending == null ? records : pending!.future;
  }

  final submitted = <(String, DateTime?)>[];
  String? refusal;

  @override
  Future<void> submit({
    required String type,
    required Uint8List bytes,
    DateTime? expiresOn,
  }) async {
    if (refusal case final message?) throw DriverDocumentException(message);
    submitted.add((type, expiresOn));
  }

  @override
  Future<Uint8List> loadDocument(String id) async {
    expect(id, 'doc-a');
    imageRequests++;
    if (imageFail) throw StateError('private signed URL');
    if (imagePending != null) return imagePending!.future;
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
    );
  }
}

void main() {
  late _Repository repository;
  late DemoState state;
  DateTime? onPhoto;
  var readerCalls = 0;
  Uint8List? pickedPdf;
  Completer<Uint8List?>? pdfPending;
  setUp(() {
    onPhoto = null;
    readerCalls = 0;
    pickedPdf = Uint8List.fromList('%PDF-1.7 test scan'.codeUnits);
    pdfPending = null;
    repository = _Repository();
    state = DemoState(
      initialUser: const DemoUser(
        email: 'driver@example.test',
        displayName: 'Driver',
        role: DemoRole.driver,
      ),
    );
  });
  tearDown(() => state.dispose());

  Widget harness({bool demo = false}) => ProviderScope(
    overrides: [
      demoStateProvider.overrideWithValue(state),
      driverDocumentsRepositoryProvider.overrideWithValue(
        demo ? null : repository,
      ),
      documentPhotoProvider.overrideWithValue(
        (source) async => Uint8List.fromList(const [0xFF, 0xD8]),
      ),
      documentPdfProvider.overrideWithValue(
        () async => pdfPending == null ? pickedPdf : pdfPending!.future,
      ),
      expiryReaderProvider.overrideWithValue((photo) async {
        readerCalls++;
        return onPhoto;
      }),
    ],
    child: MaterialApp(
      theme: AppTheme.current,
      home: const DriverDocumentsScreen(),
    ),
  );

  testWidgets(
    'registration summary and required papers stay visible while optional additions fold away',
    (tester) async {
      repository.records = const DriverRecords(
        status: 'pending_review',
        toda: 'Test TODA',
        plateNumber: 'ABC123',
        bodyNumber: 'Body 14',
        licenceExpiresOn: '2027-09-01',
        rejectionReason: 'Bring the original permit',
        documents: [_document],
      );
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.text('Pending review'), findsOneWidget);
      expect(find.text('Bring the original permit'), findsOneWidget);
      expect(find.text('2027-09-01'), findsOneWidget);
      expect(find.text('Body 14'), findsNothing);
      await tester.tap(find.text('Registration details'));
      await tester.pumpAndSettle();
      expect(find.text('Body 14'), findsOneWidget);
      await tester.tap(find.text('Registration details'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('1 of 4 on file'), 150);
      expect(find.text('Required documents'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Optional documents'), 180);
      expect(find.text('Vehicle photo (optional)'), findsNothing);
      await tester.tap(find.text('Optional documents'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Vehicle photo (optional)'),
        180,
      );
      expect(find.text('Vehicle photo (optional)'), findsOneWidget);
    },
  );

  testWidgets(
    'small screen and large text keep long notes and submitted optional records available',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const note =
          'The seal on the clearance is not readable. Bring a copy showing the full seal.';
      repository.records = const DriverRecords(
        status: 'approved',
        toda: 'Northern district tricycle operators and drivers association',
        documents: [
          DriverDocument(
            id: 'extra',
            type: 'barangay_clearance',
            status: 'rejected',
            rejectionReason: note,
          ),
        ],
      );
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.textContaining(note), 100);
      expect(find.text('Barangay clearance (optional)'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.textContaining(note));
      expect(find.text('Optional documents'), findsWidgets);
    },
  );

  testWidgets(
    'empty checklists do not count optional records or imply approval',
    (tester) async {
      repository.records = const DriverRecords(
        status: 'unverified',
        documents: [],
      );
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.text('Not verified'), findsOneWidget);
      expect(find.text('0 of 4 on file'), findsOneWidget);
      expect(find.text('No documents have been uploaded yet.'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('MTOP / franchise permit'),
        180,
      );
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, 'MTOP / franchise permit'),
          matching: find.text('Add photo or PDF'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Take a photo'), findsOneWidget);
      expect(repository.submitted, isEmpty);
    },
  );

  testWidgets(
    'Show opens modal with photo and Replace; outside tap and downward drag dismiss',
    (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Show'), 180);
      expect(find.text('Replace'), findsNothing);
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('Replace'), findsOneWidget);
      await tester.tapAt(const Offset(40, 20));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      final header = find.text('Driver\u2019s licence').last;
      await tester.fling(header, const Offset(0, 400), 1500);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(repository.imageRequests, 2);
      expect(repository.submitted, isEmpty);
    },
  );

  testWidgets('sheet keeps loading and PDF fallback honest', (tester) async {
    repository.imagePending = Completer();
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Show'), 180);
    await tester.tap(find.text('Show'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    repository.imagePending!.complete(
      Uint8List.fromList(utf8.encode('%PDF-synthetic')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Saved as a PDF'), findsOneWidget);
    expect(find.text('Replace'), findsOneWidget);
    await tester.tap(find.byTooltip('Close document'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets(
    'narrow dark theme sheet has no overflow and denial removes actions',
    (tester) async {
      AppColors.dark = true;
      addTearDown(() => AppColors.dark = false);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Show'), 150);
      await tester.ensureVisible(find.text('Show'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(find.text('Replace'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final sheet = tester.element(find.byType(InteractiveViewer));
      final container = ProviderScope.containerOf(sheet, listen: false);
      repository.fail = true;
      container.invalidate(driverRecordsProvider);
      await tester.pumpAndSettle();
      expect(find.text('Replace'), findsNothing);
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(find.text('Document unavailable'), findsOneWidget);
      await tester.tap(find.byTooltip('Close document'));
      await tester.pumpAndSettle();
      expect(find.text('Records temporarily unavailable'), findsOneWidget);
    },
  );

  testWidgets(
    'legacy records remain viewable without offering unusable uploads',
    (tester) async {
      repository.records = const DriverRecords(
        status: 'approved',
        uploadsAvailable: false,
        documents: [_document],
      );
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.textContaining('Tap a document to view it'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Driver’s licence'), 200);
      expect(find.text('Replace'), findsNothing);
      expect(find.text('Add photo or PDF'), findsNothing);
      await tester.tap(find.text('Driver’s licence'));
      await tester.pumpAndSettle();
      expect(repository.imageRequests, 1);
      expect(find.text('Replace'), findsNothing);
      expect(repository.submitted, isEmpty);
    },
  );

  testWidgets('shows loading, actual status, missing values and review notes', (
    tester,
  ) async {
    repository.pending = Completer();
    await tester.pumpWidget(harness());
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    repository.pending!.complete(_records);
    await tester.pumpAndSettle();
    expect(find.text('Pending review'), findsOneWidget);
    expect(find.text('ABC123'), findsOneWidget);
    expect(find.text('Verified'), findsNothing);
    await tester.scrollUntilVisible(find.text('Driver’s licence'), 250);
    expect(
      find.textContaining('Please supply a clearer photo'),
      findsOneWidget,
    );
    expect(find.text('Not uploaded'), findsWidgets);
  });

  // A render at 320 dp and 1.3x text squeezed a long review note into half
  // the row, a word or two a line, right-aligned.
  testWidgets('a long review note sits under its label, short values beside', (
    tester,
  ) async {
    const note =
        'The photo of your OR/CR is blurred and the plate number cannot be read. Please take a new photo in good light.';
    repository.records = const DriverRecords(
      status: 'rejected',
      toda: 'Test TODA',
      plateNumber: 'ABC123',
      rejectionReason: note,
      documents: [_document],
    );
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    final label = tester.getRect(find.text('Review note'));
    final value = tester.getRect(find.text(note));
    expect(value.top, greaterThanOrEqualTo(label.bottom));
    expect(value.left, label.left);
    final plate = tester.getRect(find.text('ABC123'));
    final plateLabel = tester.getRect(find.text('Plate number'));
    expect(plate.top, lessThan(plateLabel.bottom));
  });

  Future<void> choosePhoto(
    WidgetTester tester,
    String label, {
    String option = 'Take a photo',
  }) async {
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text(label), 250);
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, label),
        matching: find.byType(TextButton),
      ),
    );
    await tester.pumpAndSettle();
    if (find.text('Replace').evaluate().isNotEmpty) {
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text(option));
    await tester.pumpAndSettle();
  }

  testWidgets('a PDF of a permit is sent without a date', (tester) async {
    await choosePhoto(
      tester,
      'MTOP / franchise permit',
      option: 'Choose a PDF file',
    );
    expect(repository.submitted.single.$1, 'mtop_franchise');
    expect(repository.submitted.single.$2, isNull);
    expect(readerCalls, 0);
    expect(find.textContaining('will review it'), findsOneWidget);
  });

  testWidgets('a PDF licence asks for the date and never reads the file', (
    tester,
  ) async {
    onPhoto = DateTime(DateTime.now().year + 1, 1, 1);
    await choosePhoto(tester, 'Driver’s licence', option: 'Choose a PDF file');
    expect(readerCalls, 0);
    expect(find.textContaining('printed on the document'), findsOneWidget);
    expect(repository.submitted, isEmpty);
  });

  testWidgets(
    'a PDF cannot follow a driver change while the file picker is open',
    (tester) async {
      pdfPending = Completer<Uint8List?>();
      await choosePhoto(
        tester,
        'MTOP / franchise permit',
        option: 'Choose a PDF file',
      );
      state.setCurrentUser(
        const DemoUser(
          email: 'next@example.test',
          displayName: 'Next',
          role: DemoRole.driver,
        ),
      );
      await tester.pumpAndSettle();
      pdfPending!.complete(pickedPdf);
      await tester.pumpAndSettle();
      expect(repository.submitted, isEmpty);
    },
  );

  testWidgets('backing out of the file picker sends nothing', (tester) async {
    pickedPdf = null;
    await choosePhoto(
      tester,
      'MTOP / franchise permit',
      option: 'Choose a PDF file',
    );
    expect(repository.submitted, isEmpty);
  });

  testWidgets('a licence photo is sent with the date printed on it', (
    tester,
  ) async {
    final now = DateTime.now();
    onPhoto = DateTime(now.year + 2, 3, 14);
    await choosePhoto(tester, 'Driver’s licence');
    expect(repository.submitted, isEmpty, reason: 'the date is asked first');
    expect(find.textContaining('Read from your photo'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(repository.submitted.single.$1, 'drivers_license');
    expect(repository.submitted.single.$2, onPhoto);
    expect(find.textContaining('will review it'), findsOneWidget);
  });

  testWidgets(
    'a photo cannot follow a driver change during date confirmation',
    (tester) async {
      onPhoto = DateTime(DateTime.now().year + 1, 4, 15);
      await choosePhoto(tester, 'Driver’s licence');
      state.setCurrentUser(
        const DemoUser(
          email: 'next@example.test',
          displayName: 'Next',
          role: DemoRole.driver,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(repository.submitted, isEmpty);
    },
  );

  testWidgets('an unread date is never made up', (tester) async {
    await choosePhoto(tester, 'Driver’s licence');
    expect(find.textContaining('printed on the document'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(repository.submitted, isEmpty);
    expect(find.textContaining('The expiry date goes'), findsOneWidget);
  });

  testWidgets('a passed date is pointed out', (tester) async {
    onPhoto = DateTime(2024, 1, 5);
    await choosePhoto(tester, 'Driver’s licence');
    expect(find.textContaining('has passed'), findsOneWidget);
  });

  testWidgets('no date means nothing is sent', (tester) async {
    await choosePhoto(tester, 'Driver’s licence');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repository.submitted, isEmpty);
  });

  testWidgets('a refused document says why', (tester) async {
    repository.refusal = 'The connection dropped. Try again.';
    await choosePhoto(tester, 'MTOP / franchise permit');
    expect(find.text('The connection dropped. Try again.'), findsOneWidget);
  });

  testWidgets('load error is safe and retry reloads records', (tester) async {
    repository.fail = true;
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    expect(find.text('Records temporarily unavailable'), findsOneWidget);
    expect(find.textContaining('private transport'), findsNothing);
    final retry = tester.getRect(find.widgetWithText(FilledButton, 'Retry'));
    expect(retry.left, greaterThanOrEqualTo(24));
    expect(retry.center.dx, tester.getCenter(find.byType(Scaffold)).dx);
    repository.fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Test TODA'), findsOneWidget);
  });

  testWidgets(
    'refresh keeps the previous records read-only on timeout and clears them on denial',
    (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      Future<void> refresh() async {
        await tester.scrollUntilVisible(find.text('Refresh records'), 250);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Refresh records'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Refresh records'));
        await tester.pumpAndSettle();
      }

      repository.timedOut = true;
      await refresh();
      expect(repository.loads, 2);
      expect(find.text('Add photo or PDF'), findsNothing);
      await tester.scrollUntilVisible(find.text('Show'), -200);
      await tester.ensureVisible(find.text('Show'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('Replace'), findsNothing);
      await tester.tap(find.byTooltip('Close document'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Retry'), -250);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Test TODA'), findsOneWidget);
      repository.timedOut = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Show'), 200);
      repository.fail = true;
      await refresh();
      expect(find.text('Test TODA'), findsNothing);
      expect(find.text('Records temporarily unavailable'), findsOneWidget);
    },
  );

  testWidgets(
    'a timeout after switching drivers cannot show the previous records',
    (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.text('Test TODA'), findsOneWidget);
      repository.timedOut = true;
      state.setCurrentUser(
        const DemoUser(
          email: 'other@example.test',
          displayName: 'Other',
          role: DemoRole.driver,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Test TODA'), findsNothing);
      expect(find.text('Records temporarily unavailable'), findsOneWidget);
      expect(repository.loads, 2);
    },
  );

  testWidgets('missing records and demo mode have honest empty states', (
    tester,
  ) async {
    repository.records = null;
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    expect(find.text('No driver records yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(harness(demo: true));
    expect(find.text('Records unavailable'), findsOneWidget);
  });

  testWidgets('document errors retry and opening again reloads the file', (
    tester,
  ) async {
    repository.imageFail = true;
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Driver’s licence'), 250);
    await tester.tap(find.text('Driver’s licence'));
    await tester.pumpAndSettle();
    expect(find.text('Could not open this document'), findsOneWidget);
    expect(find.textContaining('private signed'), findsNothing);
    repository.imageFail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(repository.imageRequests, 2);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('Close document'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Driver’s licence'));
    await tester.pumpAndSettle();
    expect(repository.imageRequests, 3);
  });

  testWidgets(
    'profile row navigates to the viewer without a fabricated badge',
    (tester) async {
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const ProfileScreen()),
          GoRoute(
            path: '/profile/driver-documents',
            builder: (_, _) => const DriverDocumentsScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoStateProvider.overrideWithValue(state),
            driverDocumentsRepositoryProvider.overrideWithValue(repository),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      expect(find.text('Verified'), findsNothing);
      await tester.tap(find.text('Franchise & documents'));
      await tester.pumpAndSettle();
      expect(find.text('Test TODA'), findsOneWidget);
    },
  );
}
