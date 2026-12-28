import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../repositories/driver_documents_repository.dart';

class SupabaseDriverDocumentsRepository implements DriverDocumentsRepository {
  SupabaseDriverDocumentsRepository(this._client, this._http);

  final SupabaseClient _client;
  final http.Client _http;
  static const _timeout = Duration(seconds: 20);

  String _userId() {
    final id = _client.auth.currentUser?.id;
    if (id == null) throw StateError('Sign in again to view your records.');
    return id;
  }

  void _checkSession(String id) {
    if (_userId() != id) throw StateError('The account has changed.');
  }

  // The expiry column and driver self-upload were introduced together.
  // Older deployments can still show existing records and signed photos.
  Future<({PostgrestList rows, bool uploads})> _documents(String id) async {
    const fields = 'id, document_type, status, rejection_reason';
    Future<PostgrestList> read(String columns) => _client
        .from('driver_documents')
        .select(columns)
        .eq('driver_id', id)
        .order('created_at');
    try {
      return (rows: await read('$fields, expires_on'), uploads: true);
    } on PostgrestException catch (error) {
      if (!const {'42703', 'PGRST204'}.contains(error.code) ||
          !error.message.contains('expires_on')) {
        rethrow;
      }
      _checkSession(id);
      return (rows: await read(fields), uploads: false);
    }
  }

  @override
  Future<DriverRecords?> load() async {
    final id = _userId();
    final results = await Future.wait<dynamic>([
      _client
          .from('driver_profiles')
          .select(
            'body_number, plate_number, license_expires_on, verification_status, '
            'rejection_reason, toda_zones(name)',
          )
          .eq('id', id)
          .maybeSingle(),
      _client.from('profiles').select('status').eq('id', id).single(),
      _documents(id),
    ]).timeout(_timeout);
    _checkSession(id);
    final profile = results[0] as Map<String, dynamic>?;
    if (profile == null) return null;
    final documents = results[2] as ({PostgrestList rows, bool uploads});
    return DriverRecords(
      uploadsAvailable: documents.uploads,
      status: results[1]['status'] == 'suspended'
          ? 'suspended'
          : profile['verification_status'] as String,
      toda: (profile['toda_zones'] as Map?)?['name'] as String?,
      bodyNumber: profile['body_number'] as String?,
      plateNumber: profile['plate_number'] as String?,
      licenceExpiresOn: profile['license_expires_on'] as String?,
      rejectionReason: profile['rejection_reason'] as String?,
      documents: [
        for (final row in documents.rows)
          DriverDocument(
            id: row['id'] as String,
            type: row['document_type'] as String,
            status: row['status'] as String,
            rejectionReason: row['rejection_reason'] as String?,
            // A licence approved before documents had dates keeps its date on
            // the driver's record, and the server goes by that one too.
            expiresOn: DateTime.tryParse(
              (row['expires_on'] ??
                          (row['document_type'] == 'drivers_license'
                              ? profile['license_expires_on']
                              : null))
                      as String? ??
                  '',
            ),
          ),
      ],
    );
  }

  @override
  Future<Uint8List> loadDocument(String documentId) async {
    final id = _userId();
    // Re-read the path on every open/retry, including after admin replacement.
    final row = await _client
        .from('driver_documents')
        .select('storage_path')
        .eq('id', documentId)
        .eq('driver_id', id)
        .single()
        .timeout(_timeout);
    _checkSession(id);
    final path = row['storage_path'] as String;
    if (!path.startsWith('$id/') || path.split('/').contains('..')) {
      throw StateError('This document is unavailable.');
    }
    final url = await _client.storage
        .from('driver-documents')
        .createSignedUrl(path, 300)
        .timeout(_timeout);
    _checkSession(id);
    final response = await _http.get(Uri.parse(url)).timeout(_timeout);
    _checkSession(id);
    if (response.statusCode != 200) {
      throw StateError('This document could not be downloaded.');
    }
    return response.bodyBytes;
  }

  /// Photos and PDF scans, told apart by their first bytes.
  static String? _fileExtension(Uint8List b) {
    if (b.length < 12) return null;
    if (b[0] == 0xFF && b[1] == 0xD8) return 'jpg';
    if (b[0] == 0x89 && b[1] == 0x50) return 'png';
    if (b[0] == 0x52 && b[8] == 0x57 && b[9] == 0x45) return 'webp';
    if (b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46) {
      return 'pdf';
    }
    return null;
  }

  static const _contentTypes = {
    'jpg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'pdf': 'application/pdf',
  };

  /// The bucket's own limit (20261002093000_upload_limits.sql).
  static const maxBytes = 10 * 1024 * 1024;

  @override
  Future<void> submit({
    required String type,
    required Uint8List bytes,
    DateTime? expiresOn,
  }) async {
    final id = _userId();
    // By content: a phone can hand over a name with no extension, and Storage
    // refuses a file it cannot tell is a photo.
    final extension = _fileExtension(bytes);
    if (extension == null) {
      throw const DriverDocumentException(
        'That file is not a photo or PDF this app can send. Take a new picture or choose a PDF.',
      );
    }
    // Checked here so a large scan fails at once, not after a long upload.
    if (bytes.length > maxBytes) {
      throw DriverDocumentException(
        extension == 'pdf'
            ? 'That PDF is over 10 MB. Scan it again at a lower quality.'
            : 'That photo is over 10 MB. Take a new picture.',
      );
    }
    final path =
        '$id/$type-${DateTime.now().millisecondsSinceEpoch}.$extension';
    try {
      await _client.storage
          .from('driver-documents')
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: _contentTypes[extension]),
          )
          .timeout(const Duration(minutes: 2));
      _checkSession(id);
      await _client
          .rpc(
            'submit_driver_document',
            params: {
              'p_document_type': type,
              'p_storage_path': path,
              'p_expires_on': expiresOn?.toIso8601String().substring(0, 10),
            },
          )
          .timeout(_timeout);
    } on PostgrestException catch (error) {
      // A permission failure can also be generated by the database itself.
      // Keep raw server details out of the UI.
      throw DriverDocumentException(switch (error.code) {
        '42501' =>
          'Ask your LGU/TODA office to check your driver account before sending photos.',
        'PGRST202' || '42883' =>
          'Bring this document to your LGU/TODA office. In-app submission is unavailable.',
        '22023' => 'Check the photo and any expiry date before sending again.',
        _ =>
          'The photo was not accepted. Try again later or bring it to your LGU/TODA office.',
      });
    } on StorageException catch (error) {
      throw DriverDocumentException(
        error.statusCode == '413'
            ? 'That file is over 10 MB. Send a smaller one.'
            : 'The server did not accept the file. Try again later, or bring '
                  'the document to your LGU/TODA office.',
      );
    } on DriverDocumentException {
      rethrow;
    } catch (_) {
      throw const DriverDocumentException(
        'Refresh records to check whether your photo was saved before you send it again.',
      );
    }
  }
}
