import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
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
  gif('gif', 'image/gif'),
  bmp('bmp', 'image/bmp'),
  tiff('tiff', 'image/tiff'),
  heic('heic', 'image/heic'),
  heif('heif', 'image/heif'),
  avif('avif', 'image/avif'),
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
    if (at(0, 'GIF87a'.codeUnits) || at(0, 'GIF89a'.codeUnits)) return gif;
    if (at(0, 'BM'.codeUnits)) return bmp;
    if (at(0, const [0x49, 0x49, 0x2a, 0]) ||
        at(0, const [0x4d, 0x4d, 0, 0x2a])) {
      return tiff;
    }
    if (at(4, 'ftyp'.codeUnits)) {
      for (final brand in const ['heic', 'heix', 'hevc', 'hevx']) {
        if (at(8, brand.codeUnits)) return heic;
      }
      if (at(8, 'mif1'.codeUnits) || at(8, 'msf1'.codeUnits)) return heif;
      if (at(8, 'avif'.codeUnits) || at(8, 'avis'.codeUnits)) return avif;
    }
    return null;
  }
}

/// The web console's file window: the browser's own file input inside a modal
/// with Cancel. Null when the person closes it. Kept apart from
/// [documentPickerProvider] so its keys can be tested off the web.
@visibleForTesting
Future<Uint8List?> showWebDocumentPicker(BuildContext context) {
  // Material DialogRoute wraps its contents in a full-window opaque
  // semantics node. The web console keeps semantics on; that node
  // would swallow clicks before the real HTML file input sees them.
  // The general route retains a modal barrier and explicit Cancel,
  // but does not cover the platform view with that opaque node.
  return Navigator.of(context, rootNavigator: true).push<Uint8List>(
    RawDialogRoute<Uint8List>(
      barrierDismissible: false,
      barrierColor:
          Theme.of(context).dialogTheme.barrierColor ?? Colors.black54,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (dialogContext, _, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (ModalRoute.of(dialogContext)?.isCurrent == true) {
              Navigator.pop(dialogContext);
            }
          },
        },
        // On open, focus rests on the route's own focus scope, which sits
        // above this widget, so Escape never reached the shortcut until a
        // click or Tab moved focus inside. Holding focus here from the start
        // fixes that. Escape inside the browser's file input is handled by
        // NativeDocumentInput itself.
        // No semantics node of its own, so nothing new sits over the file
        // input for screen readers or clicks.
        child: Focus(
          autofocus: true,
          includeSemantics: false,
          child: SafeArea(
            child: AlertDialog(
              title: const Text('Upload a PDF or photo'),
              content: SizedBox(
                width: 340,
                child: NativeDocumentInput(
                  onPicked: (bytes) {
                    if (ModalRoute.of(dialogContext)?.isCurrent == true) {
                      Navigator.pop(dialogContext, bytes);
                    }
                  },
                  onCancel: () {
                    if (ModalRoute.of(dialogContext)?.isCurrent == true) {
                      Navigator.pop(dialogContext);
                    }
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

typedef DocumentFile = ({Uint8List bytes, DocumentKind kind});

/// A file that cannot be sent as it is. [message] says what to do about it.
class DocumentFileException implements Exception {
  const DocumentFileException(this.message);
  final String message;
}

/// Asks for one photo or PDF. Null when the person closes the file window.
final documentPickerProvider =
    Provider<Future<Uint8List?> Function(BuildContext)>(
      (ref) => (context) async {
        if (kIsWeb) return showWebDocumentPicker(context);
        final file = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(
              label: 'Photos and PDF files',
              mimeTypes: ['image/*', 'application/pdf'],
              extensions: [
                'jpg',
                'jpeg',
                'jfif',
                'png',
                'webp',
                'gif',
                'bmp',
                'tiff',
                'tif',
                'heic',
                'heif',
                'avif',
                'pdf',
              ],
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
    } else if (kind == DocumentKind.heic || kind == DocumentKind.heif) {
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
