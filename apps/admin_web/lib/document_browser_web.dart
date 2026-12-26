import 'dart:async';
import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Redraws a photo at up to 2000 px a side and answers with a JPEG, or null
/// when this browser cannot open it (HEIC outside Safari, or a broken file).
Future<Uint8List?> shrinkToJpeg(Uint8List bytes, String contentType) async {
  try {
    final photo = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: contentType),
    );
    final bitmap = await web.window.createImageBitmap(photo).toDart;
    final scale = min(1.0, 2000 / max(bitmap.width, bitmap.height));
    final canvas = web.HTMLCanvasElement()
      ..width = max(1, (bitmap.width * scale).round())
      ..height = max(1, (bitmap.height * scale).round());
    (canvas.getContext('2d')! as web.CanvasRenderingContext2D)
      ..fillStyle = 'white'
          .toJS // JPEG has no transparency
      ..fillRect(0, 0, canvas.width, canvas.height)
      ..drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    bitmap.close();
    final done = Completer<web.Blob?>();
    canvas.toBlob(
      ((web.Blob? blob) => done.complete(blob)).toJS,
      'image/jpeg',
      0.85.toJS,
    );
    final jpeg = await done.future;
    if (jpeg == null) return null;
    return (await jpeg.arrayBuffer().toDart).toDart.asUint8List();
  } catch (_) {
    return null;
  }
}

/// Opens a signed document link beside the console, with no way back into it.
void openInNewTab(String url) =>
    web.window.open(url, '_blank', 'noopener,noreferrer');
