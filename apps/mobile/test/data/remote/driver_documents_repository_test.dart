import 'dart:convert';
import 'dart:typed_data';

import 'package:arangcada/data/remote/supabase_driver_documents_repository.dart';
import 'package:arangcada/data/repositories/driver_documents_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late SupabaseClient client;
  late SupabaseDriverDocumentsRepository repository;
  late List<http.Request> requests;
  var path = 'driver-a/license.jpg';
  var suspended = false;
  String? columnError;
  String? submissionError;
  var missingProfile = false;
  var downloadStatus = 200;

  setUp(() async {
    requests = [];
    columnError = null;
    submissionError = null;
    path = 'driver-a/license.jpg';
    suspended = false;
    missingProfile = false;
    downloadStatus = 200;
    final transport = MockClient((request) async {
      requests.add(request);
      dynamic body;
      final uri = request.url;
      if (uri.path.endsWith('/token')) {
        body = {
          'access_token': 'test-token',
          'refresh_token': 'test-refresh-token',
          'token_type': 'bearer',
          'expires_in': 3600,
          'user': {
            'id': 'driver-a',
            'email': 'driver@example.test',
            'aud': 'authenticated',
            'role': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-09-01T00:00:00Z',
          },
        };
      } else if (request.method == 'POST' &&
          uri.path.contains('/object/driver-documents/')) {
        body = {'Key': uri.path.split('/object/').last};
      } else if (uri.path.endsWith('/rpc/submit_driver_document')) {
        if (submissionError != null) {
          return http.Response(
            jsonEncode({
              'code': submissionError,
              'message': 'private server detail',
            }),
            403,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        body = {
          'driver_id': 'driver-a',
          'document_type': 'drivers_license',
          'status': 'pending',
        };
      } else if (uri.path.endsWith('/driver_profiles')) {
        body = missingProfile
            ? null
            : {
                'body_number': '024',
                'plate_number': 'ABC123',
                'license_expires_on': '2027-09-01',
                'verification_status': 'pending_review',
                'toda_zones': {'name': 'Test TODA'},
              };
      } else if (uri.path.endsWith('/profiles')) {
        body = {'status': suspended ? 'suspended' : 'active'};
      } else if (uri.path.endsWith('/driver_documents')) {
        if (columnError != null &&
            uri.queryParameters['select']!.contains('expires_on')) {
          return http.Response(
            jsonEncode({
              'code': columnError,
              'message': 'column driver_documents.expires_on does not exist',
            }),
            400,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        body = uri.queryParameters['select'] == 'storage_path'
            ? {'storage_path': path}
            : [
                {
                  'id': 'doc-a',
                  'document_type': 'drivers_license',
                  'status': 'rejected',
                  'rejection_reason': 'Image is blurred',
                },
              ];
      } else if (request.method == 'POST' &&
          uri.path.contains('/object/sign/')) {
        body = {
          'signedURL':
              '/object/sign/driver-documents/driver-a/license.jpg?token=synthetic',
        };
      } else if (request.method == 'GET' &&
          uri.path.contains('/object/sign/')) {
        return http.Response.bytes([1, 2, 3], downloadStatus);
      } else {
        throw StateError('Unexpected test request: ${uri.path}');
      }
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    });
    client = SupabaseClient(
      'https://example.test',
      'test-anon-key',
      httpClient: transport,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    repository = SupabaseDriverDocumentsRepository(client, transport);
    await client.auth.signInWithPassword(
      email: 'driver@example.test',
      password: 'synthetic',
    );
    requests.clear();
  });

  tearDown(() => client.dispose());

  test('loads only own records and maps actual review results', () async {
    final records = (await repository.load())!;
    expect(records.toda, 'Test TODA');
    expect(records.plateNumber, 'ABC123');
    expect(records.status, 'pending_review');
    expect(records.documents.single.rejectionReason, 'Image is blurred');
    expect(requests, hasLength(3));
    for (final request in requests) {
      final key = request.url.path.endsWith('/driver_documents')
          ? 'driver_id'
          : 'id';
      expect(request.url.queryParameters[key], 'eq.driver-a');
      expect(request.method, 'GET');
      expect(
        request.url.queryParameters['select'],
        isNot(contains('storage_path')),
      );
    }
  });

  test(
    'older server still shows own records without upload controls',
    () async {
      columnError = '42703';
      final records = (await repository.load())!;
      expect(records.uploadsAvailable, isFalse);
      expect(records.plateNumber, 'ABC123');
      expect(records.documents.single.expiresOn, DateTime(2027, 9, 1));
      final queries = requests.where(
        (r) => r.url.path.endsWith('/driver_documents'),
      );
      expect(queries, hasLength(2));
      expect(
        queries.last.url.queryParameters['select'],
        isNot(contains('expires_on')),
      );
      for (final query in queries) {
        expect(query.url.queryParameters['driver_id'], 'eq.driver-a');
        expect(query.method, 'GET');
      }
    },
  );

  test(
    'uploads a driver photo then links the same path and expiry for review',
    () async {
      await repository.submit(
        type: 'drivers_license',
        bytes: Uint8List.fromList([0xff, 0xd8, ...List.filled(20, 0)]),
        expiresOn: DateTime(2028, 3, 1),
      );
      expect(requests, hasLength(2));
      final storagePath = requests.first.url.path
          .split('/object/driver-documents/')
          .last;
      expect(storagePath, startsWith('driver-a/drivers_license-'));
      expect(storagePath, endsWith('.jpg'));
      expect(requests.last.url.path, '/rest/v1/rpc/submit_driver_document');
      expect(jsonDecode(requests.last.body), {
        'p_document_type': 'drivers_license',
        'p_storage_path': storagePath,
        'p_expires_on': '2028-03-01',
      });
    },
  );

  test('uploads a PDF scan as application/pdf with a .pdf name', () async {
    await repository.submit(
      type: 'or_cr',
      bytes: Uint8List.fromList([
        ...'%PDF-1.7'.codeUnits,
        ...List.filled(20, 0),
      ]),
      expiresOn: DateTime(2028, 3, 1),
    );
    expect(requests, hasLength(2));
    final upload = requests.first;
    final storagePath = upload.url.path.split('/object/driver-documents/').last;
    // The storage rule only takes jpg, png, webp or pdf names.
    expect(storagePath, matches(RegExp(r'^driver-a/or_cr-\d{10,16}\.pdf$')));
    // The SDK sends a multipart form; the file part carries the type.
    expect(
      latin1.decode(upload.bodyBytes).toLowerCase(),
      contains('content-type: application/pdf'),
    );
  });

  test('a file that is neither a photo nor a PDF is never uploaded', () async {
    await expectLater(
      repository.submit(
        type: 'mtop_franchise',
        bytes: Uint8List.fromList('PK zip archive data!'.codeUnits),
      ),
      throwsA(isA<DriverDocumentException>()),
    );
    expect(requests, isEmpty);
  });

  test('an oversized PDF fails before any upload', () async {
    final big = Uint8List(SupabaseDriverDocumentsRepository.maxBytes + 1)
      ..setAll(0, '%PDF-1.7'.codeUnits);
    await expectLater(
      repository.submit(type: 'mtop_franchise', bytes: big),
      throwsA(
        isA<DriverDocumentException>().having(
          (error) => error.message,
          'message',
          contains('10 MB'),
        ),
      ),
    );
    expect(requests, isEmpty);
  });

  test(
    'failed submissions give office guidance without exposing server details',
    () async {
      for (final code in ['PGRST202', '42501']) {
        submissionError = code;
        await expectLater(
          repository.submit(
            type: 'vehicle_photo',
            bytes: Uint8List.fromList([0xff, 0xd8, ...List.filled(20, 0)]),
          ),
          throwsA(
            isA<DriverDocumentException>().having(
              (error) => error.message,
              'message',
              allOf(
                contains('LGU/TODA'),
                isNot(contains('private')),
                isNot(contains('connection')),
              ),
            ),
          ),
        );
      }
    },
  );

  test('permission errors never trigger a legacy records query', () async {
    columnError = '42501';
    await expectLater(repository.load(), throwsA(isA<PostgrestException>()));
    expect(requests, hasLength(3));
  });

  test('account suspension overrides registration approval state', () async {
    suspended = true;
    expect((await repository.load())!.status, 'suspended');
  });

  test('missing registration returns an empty result', () async {
    missingProfile = true;
    expect(await repository.load(), isNull);
  });

  test('signs own document for five minutes and returns bytes', () async {
    expect(await repository.loadDocument('doc-a'), [1, 2, 3]);
    expect(requests.first.url.queryParameters['driver_id'], 'eq.driver-a');
    expect(requests.first.url.queryParameters['id'], 'eq.doc-a');
    final signing = requests.singleWhere((r) => r.method == 'POST');
    expect(jsonDecode(signing.body)['expiresIn'], 300);
    expect(
      signing.url.path,
      contains('/driver-documents/driver-a/license.jpg'),
    );
    await repository.loadDocument('doc-a');
    expect(requests.where((r) => r.method == 'POST'), hasLength(2));
  });

  test(
    'refuses another owner or traversal before requesting a signed URL',
    () async {
      for (final invalid in [
        'driver-b/license.jpg',
        'driver-a/../driver-b/license.jpg',
      ]) {
        path = invalid;
        await expectLater(repository.loadDocument('doc-a'), throwsStateError);
      }
      expect(requests.where((r) => r.method == 'POST'), isEmpty);
    },
  );

  test(
    'failed download reports failure instead of returning error-page bytes',
    () async {
      downloadStatus = 403;
      await expectLater(repository.loadDocument('doc-a'), throwsStateError);
    },
  );

  test('signed-out users cannot request records or signed URLs', () async {
    final anonymous = SupabaseClient(
      'https://example.test',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final transport = MockClient(
      (_) async => throw StateError('Must not send'),
    );
    addTearDown(anonymous.dispose);
    addTearDown(transport.close);
    final repo = SupabaseDriverDocumentsRepository(anonymous, transport);
    await expectLater(repo.load(), throwsStateError);
    await expectLater(repo.loadDocument('doc-a'), throwsStateError);
  });
}
