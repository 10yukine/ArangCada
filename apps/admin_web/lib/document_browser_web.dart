import 'dart:async';
import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'package:web/web.dart' as web;
import 'package:flutter/material.dart';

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

/// Reserve the tab during the actual click, before minting a fresh signed
/// link. The destination never gets an opener into the admin console.
Future<void> openInNewTab(Future<String> Function() loadUrl) async {
  final tab = web.window.open('about:blank', '_blank');
  if (tab == null) throw StateError('The browser blocked a new tab.');
  try {
    tab.opener = null;
    final link = tab.document.createElement('a') as web.HTMLAnchorElement
      ..href = await loadUrl()
      ..target = '_self'
      ..rel = 'noopener noreferrer'
      ..referrerPolicy = 'no-referrer';
    tab.document.body!.appendChild(link);
    link.click();
  } catch (_) {
    tab.close();
    rethrow;
  }
}

/// Directly tapped native file input: no synthetic click or delayed gesture.
/// Closing the dialog still works if a browser never sends the cancel event.
class NativeDocumentInput extends StatefulWidget {
  const NativeDocumentInput({
    super.key,
    required this.onPicked,
    required this.onCancel,
  });
  final ValueChanged<Uint8List> onPicked;
  final VoidCallback onCancel;

  @override
  State<NativeDocumentInput> createState() => _NativeDocumentInputState();
}

class _NativeDocumentInputState extends State<NativeDocumentInput> {
  bool _reading = false;
  String? _error;

  Future<void> _read(web.HTMLInputElement input) async {
    if (_reading || !mounted) return;
    final file = input.files?.item(0);
    if (file == null) return;
    _reading = true;
    input.disabled = true;
    setState(() => _error = null);
    try {
      // Keep the existing preparation rule: a large photo may shrink below
      // the 10 MiB upload limit. The prepared bytes, not its name, decide.
      final bytes = (await file.arrayBuffer().toDart).toDart.asUint8List();
      if (mounted) widget.onPicked(bytes);
    } catch (_) {
      input.value = '';
      if (mounted) {
        setState(
          () => _error = 'Could not read that file. Try choosing it again.',
        );
      }
    } finally {
      _reading = false;
      input.disabled = false;
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Choose a photo or PDF. Uploads are limited to 10 MB.'),
      const SizedBox(height: 12),
      SizedBox(
        height: 48,
        width: double.infinity,
        child: HtmlElementView.fromTagName(
          tagName: 'input',
          onElementCreated: (element) {
            final input = element as web.HTMLInputElement;
            input
              ..type = 'file'
              ..accept =
                  'image/*,application/pdf,.pdf,.heic,.heif,.avif,.tif,.tiff';
            input.setAttribute('aria-label', 'Choose a photo or PDF');
            final foreground = Theme.of(context).colorScheme.onSurface;
            input.style
              ..boxSizing = 'border-box'
              ..width = '100%'
              ..height = '48px'
              ..fontSize = '16px'
              ..cursor = 'pointer'
              ..color =
                  '#${(foreground.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';
            input.onchange = ((web.Event _) {
              unawaited(_read(input));
            }).toJS;
            input.onkeydown = ((web.KeyboardEvent event) {
              if (event.key == 'Escape' && mounted && !_reading) {
                event.preventDefault();
                event.stopPropagation();
                widget.onCancel();
              }
            }).toJS;
            input.addEventListener(
              'cancel',
              ((web.Event _) {
                if (mounted && !_reading) widget.onCancel();
              }).toJS,
            );
          },
        ),
      ),
      if (_error case final error?)
        Semantics(
          liveRegion: true,
          child: Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
    ],
  );
}
