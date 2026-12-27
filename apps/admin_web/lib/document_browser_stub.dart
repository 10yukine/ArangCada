import 'dart:typed_data';
import 'package:flutter/material.dart';

/// See document_browser_web.dart.
Future<Uint8List?> shrinkToJpeg(Uint8List bytes, String contentType) async =>
    null;

/// See document_browser_web.dart.
Future<void> openInNewTab(Future<String> Function() loadUrl) async {
  await loadUrl();
}

/// Web-only; other platforms use the file_selector picker instead.
class NativeDocumentInput extends StatelessWidget {
  const NativeDocumentInput({
    super.key,
    required this.onPicked,
    required this.onCancel,
  });
  final ValueChanged<Uint8List> onPicked;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
