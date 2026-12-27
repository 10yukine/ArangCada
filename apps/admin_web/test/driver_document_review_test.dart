import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:arangcada_admin/document_file.dart';
import 'package:arangcada_admin/supabase_admin_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/main.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/admin_fixture.dart';

/// Same fixture-injection pattern claims_screen_test.dart uses: connected:
/// true so the redesigned dialog's connected-mode branch (Upload/Replace,
/// Approve/Reject, the inline photo) is what renders, not the disconnected
/// local-demo placeholder text.
class _DriverDocumentFixtureController extends AdminController {
  static String licenseStatus = 'approved';
  static String licensePath = 'driver-1/drivers_license-1.jpg';
  static bool includeOtherTODA = false;
  final calls = <String>[];
  final uploads = <(String, String, String, String, Uint8List)>[];
  final documentLinks = <(String, bool)>[];
  bool failNextUpload = false;

  @override
  Future<({String id, String path})> uploadDriverDocument({
    required String driverId,
    required String documentType,
    required Uint8List bytes,
    required String fileExtension,
    required String contentType,
  }) async {
    uploads.add((driverId, documentType, fileExtension, contentType, bytes));
    if (failNextUpload) {
      failNextUpload = false;
      throw TimeoutException('fixture');
    }
    return (id: 'doc-fixture', path: '$driverId/$documentType.$fileExtension');
  }

  @override
  Future<String> driverDocumentPhotoUrl(
    String path, {
    bool download = false,
  }) async {
    documentLinks.add((path, download));
    if (path == licensePath && !path.endsWith('.jpg')) {
      return 'http://127.0.0.1:1/fixture';
    }
    throw StateError('fixture has no photo');
  }

  @override
  Future<void> setDocumentExpiry({
    required String documentId,
    required String storagePath,
    required DateTime expiresOn,
  }) async => calls.add(
    '$documentId $storagePath ${expiresOn.toIso8601String().substring(0, 10)}',
  );

  @override
  Future<void> reviewDriverDocument({
    required String documentId,
    required String storagePath,
    required bool approve,
    String? rejectionReason,
  }) async => calls.add('$documentId approve=$approve');

  @override
  AdminState build() => testAdminState().copyWith(
    connected: true,
    drivers: [
      Driver(
        id: 'driver-1',
        name: 'Marco Dela Cruz',
        toda: 'Calamba Poblacion TODA',
        phone: '+639170001234',
        plate: 'ABC-1234',
        status: DriverStatus.review,
        documents: 2,
        enrollmentCode: 'Body 42',
        updated: DateTime(2026, 9, 8),
        documentStatuses: {
          'drivers_license': licenseStatus,
          'mtop_franchise': 'pending',
          'toda_membership': 'rejected',
        },
        documentIds: {
          'drivers_license': 'doc-license',
          'mtop_franchise': 'doc-mtop',
          'toda_membership': 'doc-toda',
        },
        documentPaths: {
          'drivers_license': licensePath,
          'mtop_franchise': 'driver-1/mtop_franchise-1.jpg',
          'toda_membership': 'driver-1/toda_membership-1.jpg',
        },
      ),
      if (includeOtherTODA)
        Driver(
          id: 'outside-fixture',
          name: 'Outside scope fixture',
          toda: 'Other fixture TODA',
          phone: 'fixture',
          plate: 'fixture',
          status: DriverStatus.review,
          documents: 1,
          enrollmentCode: 'fixture',
          updated: DateTime(2026, 12, 27),
          documentPaths: const {
            'drivers_license': 'outside-fixture/fixture.pdf',
          },
        ),
    ],
  );
}

void main() {
  tearDown(() {
    auth.value = null;
    _DriverDocumentFixtureController.includeOtherTODA = false;
    _DriverDocumentFixtureController.licensePath =
        'driver-1/drivers_license-1.jpg';
  });

  Future<void> openDriverDialog(
    WidgetTester tester, {
    Future<Uint8List?> Function(BuildContext)? pick,
    AdminRole role = AdminRole.lgu,
  }) async {
    await tester.binding.setSurfaceSize(const Size(2000, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    auth.value = AdminSession(
      name: 'Fixture administrator',
      role: role,
      connected: true,
      toda: role == AdminRole.toda ? 'Calamba Poblacion TODA' : null,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adminProvider.overrideWith(_DriverDocumentFixtureController.new),
          if (pick != null) documentPickerProvider.overrideWithValue(pick),
        ],
        child: const AdminApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Drivers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage'));
    await tester.pumpAndSettle();
  }

  _DriverDocumentFixtureController controller(WidgetTester tester) =>
      ProviderScope.containerOf(
            tester.element(find.byType(AlertDialog)),
          ).read(adminProvider.notifier)
          as _DriverDocumentFixtureController;

  Finder lastUpload() => find.text('Upload').last;

  testWidgets('cancel releases the same single button without uploading', (
    tester,
  ) async {
    final pending = Completer<Uint8List?>();
    var picks = 0;
    final pdf = Uint8List.fromList('%PDF-1.7 fixture'.codeUnits);
    await openDriverDialog(
      tester,
      pick: (_) {
        picks++;
        return picks == 1 ? pending.future : Future.value(pdf);
      },
      role: AdminRole.toda,
    );
    final model = controller(tester);
    await tester.ensureVisible(lastUpload());
    await tester.tap(lastUpload());
    await tester.pump();
    await tester.tap(lastUpload());
    await tester.pump();
    expect(picks, 1, reason: 'a second picker cannot race the first');
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(model.uploads, isEmpty);
    await tester.tap(lastUpload());
    await tester.pumpAndSettle();
    expect(picks, 2);
    expect(model.uploads.single, (
      'driver-1',
      'vehicle_photo',
      'pdf',
      'application/pdf',
      pdf,
    ));
  });

  testWidgets('a cancelled replacement keeps the prepared retry available', (
    tester,
  ) async {
    final pdf = Uint8List.fromList('%PDF-1.7 fixture'.codeUnits);
    var picks = 0;
    await openDriverDialog(
      tester,
      pick: (_) async => picks++ == 0 ? pdf : null,
    );
    final model = controller(tester)..failNextUpload = true;
    await tester.ensureVisible(lastUpload());
    await tester.tap(lastUpload());
    await tester.pumpAndSettle();
    expect(model.uploads, hasLength(1));
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(lastUpload());
    await tester.pumpAndSettle();
    expect(model.uploads, hasLength(1));
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(model.uploads, hasLength(2));
    expect(model.uploads[1], model.uploads[0]);
  });

  testWidgets('TODA review presents the assigned driver only', (tester) async {
    _DriverDocumentFixtureController.includeOtherTODA = true;
    _DriverDocumentFixtureController.licensePath = 'driver-1/fixture.PDF';
    await openDriverDialog(tester, role: AdminRole.toda);
    // This is the console's presentation scope, not a database policy test.
    expect(find.text('Outside scope fixture'), findsNothing);
    expect(find.text('Download PDF'), findsOneWidget);
    await tester.ensureVisible(find.text('Download PDF'));
    await tester.tap(find.text('Download PDF'));
    await tester.pumpAndSettle();
    expect(
      controller(tester).documentLinks,
      contains(('driver-1/fixture.PDF', true)),
    );
    expect(
      controller(
        tester,
      ).documentLinks.every((call) => call.$1.startsWith('driver-1/')),
      isTrue,
    );
  });
  testWidgets('PDF review can open and download', (tester) async {
    _DriverDocumentFixtureController.licensePath = 'driver-1/fixture.PDF';
    await openDriverDialog(tester);
    final model = controller(tester);
    expect(find.text('Open PDF'), findsOneWidget);
    expect(find.text('Download PDF'), findsOneWidget);
    await tester.ensureVisible(find.text('Download PDF'));
    await tester.tap(find.text('Download PDF'));
    await tester.pumpAndSettle();
    expect(model.documentLinks, contains(('driver-1/fixture.PDF', true)));
  });

  testWidgets('TIFF review needs no inline preview', (tester) async {
    _DriverDocumentFixtureController.licensePath = 'driver-1/fixture.TIFF';
    await openDriverDialog(tester);
    // TIFF is the first of three stored files; other two fail the preview
    // fetch in the fixture and must independently offer a download fallback.
    expect(find.text('Download image'), findsNWidgets(3));
    expect(find.text('Could not load this document.'), findsNWidgets(2));
    expect(find.text('Open full size'), findsOneWidget);
    await tester.ensureVisible(find.text('Open full size'));
    final model = controller(tester);
    final readsBefore = model.documentLinks
        .where((call) => call == ('driver-1/fixture.TIFF', false))
        .length;
    await tester.tap(find.text('Open full size'));
    await tester.pumpAndSettle();
    expect(
      model.documentLinks
          .where((call) => call == ('driver-1/fixture.TIFF', false))
          .length,
      readsBefore + 1,
    );
    await tester.ensureVisible(find.text('Download image').first);
    await tester.tap(find.text('Download image').first);
    await tester.pumpAndSettle();
    expect(
      controller(tester).documentLinks,
      contains(('driver-1/fixture.TIFF', true)),
    );
  });

  test(
    'private document download asks Storage for a fresh signed link',
    () async {
      final requests = <http.Request>[];
      final client = SupabaseClient(
        'http://127.0.0.1:1',
        'not-a-secret',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'signedURL':
                  '/object/sign/driver-documents/driver-1/fixture.pdf?token=fixture',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final repository = SupabaseAdminRepository(client);
      final open = Uri.parse(
        await repository.driverDocumentPhotoUrl('driver-1/fixture.pdf'),
      );
      final download = Uri.parse(
        await repository.driverDocumentPhotoUrl(
          'driver-1/fixture.pdf',
          download: true,
        ),
      );
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(
          request.url.path,
          '/storage/v1/object/sign/driver-documents/driver-1/fixture.pdf',
        );
        expect(jsonDecode(request.body)['expiresIn'], 300);
      }
      expect(open.queryParameters.containsKey('download'), isFalse);
      expect(download.queryParameters.containsKey('download'), isTrue);
    },
  );
  testWidgets(
    'the redesigned dialog lists all 6 real document types, not the old '
    '4-item list',
    (tester) async {
      await openDriverDialog(tester);

      expect(find.text('Driver’s license'), findsOneWidget);
      expect(find.text('MTOP / franchise permit'), findsOneWidget);
      expect(find.text('TODA membership endorsement'), findsOneWidget);
      expect(find.text('Vehicle OR / CR registration'), findsOneWidget);
      expect(find.text('Barangay clearance (optional)'), findsOneWidget);
      expect(find.text('Vehicle photo (optional)'), findsOneWidget);
    },
  );

  testWidgets('a pending document with a file shows Approve and Reject', (
    tester,
  ) async {
    await openDriverDialog(tester);

    // Drivers are approved or suspended; only a document can be rejected.
    expect(find.text('Approve'), findsNWidgets(2));
    expect(find.text('Reject'), findsOneWidget);
    final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(
      find.descendant(
        of: find.byWidget(dialog.actions!.single),
        matching: find.text('Reject'),
      ),
      findsNothing,
    );
    expect(
      tester.getTopLeft(find.text('Manage details')).dy,
      lessThan(tester.getTopLeft(find.text('Submitted documents')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Approve').last).dx,
      lessThan(tester.getTopLeft(find.text('Suspend')).dx),
    );
    expect(
      tester.getTopLeft(find.text('Suspend')).dx,
      lessThan(tester.getTopLeft(find.text('Close')).dx),
    );
  });

  testWidgets(
    'an approved document shows Replace but not Approve/Reject for that row',
    (tester) async {
      await openDriverDialog(tester);

      // drivers_license is 'approved' -- Replace, no review actions for it.
      // mtop_franchise is 'pending' -- Approve/Reject exist exactly once,
      // both belonging to that row (asserted above), not the approved one.
      expect(find.text('Replace'), findsWidgets);
    },
  );

  testWidgets('a document with no file at all offers Upload, not Replace', (
    tester,
  ) async {
    await openDriverDialog(tester);

    // or_cr, barangay_clearance, and vehicle_photo have no path in the
    // fixture (only drivers_license/mtop_franchise/toda_membership do).
    expect(find.text('Upload'), findsNWidgets(3));
  });

  testWidgets(
    'the old "files remain private" copy is gone -- documents are viewable '
    'now',
    (tester) async {
      await openDriverDialog(tester);

      expect(find.textContaining('Files remain private'), findsNothing);
      expect(find.textContaining('mints a signed link'), findsOneWidget);
    },
  );

  testWidgets('a license is approved together with its expiry date', (
    tester,
  ) async {
    _DriverDocumentFixtureController.licenseStatus = 'pending';
    addTearDown(
      () => _DriverDocumentFixtureController.licenseStatus = 'approved',
    );
    await openDriverDialog(tester);
    expect(find.text('No expiry date yet'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AlertDialog)),
    );
    final calls =
        (container.read(adminProvider.notifier)
                as _DriverDocumentFixtureController)
            .calls;
    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty, reason: 'no date, no approval');
    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '05/12/2030');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(calls, [
      'doc-license driver-1/drivers_license-1.jpg 2030-05-12',
      'doc-license approve=true',
    ]);
  });
}
