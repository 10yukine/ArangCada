import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'document_browser_stub.dart'
    if (dart.library.js_interop) 'document_browser_web.dart';

export 'document_browser_stub.dart'
    if (dart.library.js_interop) 'document_browser_web.dart'
    show openInNewTab;

/// The bucket's own limit (20261002093000_upload_limits.sql).
const maxDocumentBytes = 10 * 1024 * 1024;

/// What the file is, read from its first bytes. A name can be missing, wrong
/// or one Storage doesn't know: Windows saves a JPEG from the web as `.jfif`,
/// and Storage turns that away because it cannot tell it is a photo.
enum DocumentKind {
  jpeg('jpg', 'image/jpeg'),
  png('png', 'image/png'),
  webp('webp', 'image/webp'),
  heic('heic', 'image/heic'),
  pdf('pdf', 'application/pdf');

  const DocumentKind(this.extension, this.contentType);
  final String extension;
  final String contentType;

  static DocumentKind? of(Uint8List bytes) {
    bool at(int offset, List<int> signature) {
      if (bytes.length < offset + signature.length) return false;
      for (var i = 0; i < signature.length; i++) {
        if (bytes[offset + i] != signature[i]) return false;
      }
      return true;
    }

    if (at(0, const [0xFF, 0xD8, 0xFF])) return jpeg;
    if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return png;
    if (at(0, const [0x25, 0x50, 0x44, 0x46])) return pdf; // %PDF
    if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return webp;
    if (at(4, 'ftyp'.codeUnits)) {
      for (final brand in const ['heic', 'heix', 'hevc', 'mif1', 'msf1']) {
        if (at(8, brand.codeUnits)) return heic;
      }
    }
    return null;
  }
}

typedef DocumentFile = ({Uint8List bytes, DocumentKind kind});

/// A file that cannot be sent as it is. [message] says what to do about it.
class DocumentFileException implements Exception {
  const DocumentFileException(this.message);
  final String message;
}

/// Asks for one photo or PDF. Null when the person closes the file window.
final documentPickerProvider = Provider<Future<Uint8List?> Function()>(
  (ref) => () async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Photos and PDF files',
          mimeTypes: ['image/*', 'application/pdf'],
          extensions: ['jpg', 'jpeg', 'jfif', 'png', 'webp', 'heic', 'pdf'],
          webWildCards: ['image/*'],
        ),
      ],
    );
    return file?.readAsBytes();
  },
);

/// Checks [bytes] and gets them ready to send. Photos are scaled to 2000 px
/// and saved as JPEG, which keeps them small on a slow connection and leaves
/// out the location a phone writes into them.
Future<DocumentFile> prepareDocument(
  Uint8List bytes, {
  Future<Uint8List?> Function(Uint8List bytes, String contentType) shrink =
      shrinkToJpeg,
}) async {
  if (bytes.isEmpty) {
    throw const DocumentFileException('That file is empty. Choose another.');
  }
  final kind = DocumentKind.of(bytes);
  if (kind == null) {
    throw const DocumentFileException(
      'That file is not a photo or a PDF. Choose a JPG, PNG or PDF.',
    );
  }
  var file = (bytes: bytes, kind: kind);
  if (kind != DocumentKind.pdf) {
    final smaller = await shrink(bytes, kind.contentType);
    if (smaller != null) {
      file = (bytes: smaller, kind: DocumentKind.jpeg);
    } else if (kind == DocumentKind.heic) {
      throw const DocumentFileException(
        'This browser cannot open iPhone HEIC photos. Save the photo as JPG '
        'or PDF, then choose it again.',
      );
    }
  }
  if (file.bytes.length > maxDocumentBytes) {
    throw const DocumentFileException(
      'That file is over 10 MB. Choose a smaller one, or a photo of the page.',
    );
  }
  return file;
}

/// What to tell someone whose file did not go through.
String uploadFailureMessage(Object error) {
  final (code, detail) = switch (error) {
    StorageException(:final statusCode, :final message) => (
      statusCode ?? '',
      message.toLowerCase(),
    ),
    PostgrestException(:final code, :final message) => (
      code ?? '',
      message.toLowerCase(),
    ),
    _ => ('', ''),
  };
  if (error is AuthException || code == '401' || detail.contains('jwt')) {
    return 'Your session ended. Sign in again, then upload the file.';
  }
  if (code == '413' || detail.contains('maximum allowed size')) {
    return 'That file is over 10 MB. Choose a smaller one.';
  }
  if (code == '415' || detail.contains('mime type')) {
    return 'That file type is not accepted. Choose a JPG, PNG or PDF.';
  }
  if (code == '403' || code == '42501' || detail.contains('row-level')) {
    return 'Your account cannot add documents for this driver. Check that the '
        'driver belongs to your TODA.';
  }
  if (error is StorageException || error is PostgrestException) {
    return 'The server did not accept the file. Try again.';
  }
  return 'The connection dropped before the file was saved. Try again.';
}
