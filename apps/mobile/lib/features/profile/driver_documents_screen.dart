import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/theme/app_dimensions.dart';
import '../../core/widgets/empty_state_card.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/repositories/driver_documents_repository.dart';
import '../../domain/models/demo_user.dart';

class DriverDocumentsScreen extends ConsumerStatefulWidget {
  const DriverDocumentsScreen({super.key});

  @override
  ConsumerState<DriverDocumentsScreen> createState() =>
      _DriverDocumentsScreenState();
}

class _DriverDocumentsScreenState extends ConsumerState<DriverDocumentsScreen> {
  Future<DriverRecords?>? _records;

  String? _sending;

  void _reload() => setState(() {
    _records = ref.read(driverDocumentsRepositoryProvider)?.load();
    ref.invalidate(driverRecordsProvider);
  });

  void _say(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  /// Photo first, then the date on it, then send. Backing out of either step
  /// sends nothing.
  Future<void> _sendDocument(String type) async {
    final repository = ref.read(driverDocumentsRepositoryProvider);
    if (repository == null || _sending != null) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              subtitle: const Text('Lay it flat and keep all four corners in.'),
              onTap: () => Navigator.pop(sheet, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(sheet, ImageSource.gallery),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    Uint8List? bytes;
    try {
      bytes = await ref.read(documentPhotoProvider)(source);
    } catch (_) {
      if (mounted) _say('Could not open the camera or gallery.');
      return;
    }
    if (bytes == null || !mounted) return;
    DateTime? expiresOn;
    if (DriverDocument.dated.contains(type)) {
      // Shows the card as busy while the photo is read.
      setState(() => _sending = type);
      final read = await ref.read(expiryReaderProvider)(bytes);
      if (!mounted) return;
      setState(() => _sending = null);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final last = DateTime(today.year + 10, today.month, today.day);
      final usable =
          read != null && !read.isBefore(today) && !read.isAfter(last);
      expiresOn = await showDatePicker(
        context: context,
        helpText: usable
            ? 'Read from your photo. Check it against the document.'
            : read != null && read.isBefore(today)
            ? 'The date on this photo has passed. Is it the renewed one?'
            : 'Expiry date printed on the document',
        // No date of ours to press OK on by mistake.
        initialDate: usable ? read : null,
        firstDate: today,
        lastDate: DateTime(today.year + 10, today.month, today.day),
      );
      if (!mounted) return;
      if (expiresOn == null) {
        _say('Not sent. The expiry date goes with this document.');
        return;
      }
    }
    setState(() => _sending = type);
    try {
      await repository.submit(type: type, bytes: bytes, expiresOn: expiresOn);
      if (!mounted) return;
      _say('Sent. Your LGU/TODA office will review it.');
      _reload();
    } on DriverDocumentException catch (error) {
      if (mounted) _say(error.message);
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(demoStateProvider).currentUser;
    final repository = ref.watch(driverDocumentsRepositoryProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Franchise & documents')),
      body: SafeArea(
        child: user?.role != DemoRole.driver
            ? const Center(
                child: Text('These records are available to drivers.'),
              )
            : repository == null
            ? const Align(
                alignment: Alignment.topCenter,
                child: EmptyStateCard(
                  icon: Icons.description_outlined,
                  title: 'Records unavailable',
                  message:
                      'Sign in with your registered driver account to view LGU/TODA records. Demo accounts have no uploaded documents.',
                ),
              )
            : FutureBuilder<DriverRecords?>(
                future: _records ??= repository.load(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Align(
                      alignment: Alignment.topCenter,
                      child: EmptyStateCard(
                        icon: Icons.cloud_off,
                        title: 'Could not load your records',
                        message: 'Check your connection and try again.',
                        actionLabel: 'Retry',
                        onAction: _reload,
                      ),
                    );
                  }
                  final records = snapshot.data;
                  if (records == null) {
                    return Align(
                      alignment: Alignment.topCenter,
                      child: EmptyStateCard(
                        icon: Icons.description_outlined,
                        title: 'No driver records yet',
                        message:
                            'Contact your LGU/TODA office to check your registration.',
                        actionLabel: 'Refresh',
                        onAction: _reload,
                      ),
                    );
                  }
                  return ListView(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    children: [
                      const Text(
                        'Send a clear photo of each document. Your LGU/TODA office checks it before it counts. You can also bring your papers there and they will add them for you.',
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _RecordField(
                        'Registration status',
                        _status(records.status),
                      ),
                      if (records.rejectionReason != null)
                        _RecordField('Review note', records.rejectionReason),
                      _RecordField('TODA', records.toda),
                      _RecordField('Body number', records.bodyNumber),
                      _RecordField('Plate number', records.plateNumber),
                      _RecordField('Licence expiry', records.licenceExpiresOn),
                      const _RecordField(
                        'MTOP / franchise number',
                        'See your uploaded franchise permit below.',
                      ),
                      const Divider(),
                      Text(
                        'Documents',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (records.documents.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: AppSpacing.md,
                          ),
                          child: Text('No documents have been uploaded yet.'),
                        ),
                      for (final entry in DriverDocument.labels.entries)
                        Builder(
                          builder: (context) {
                            final matches = records.documents.where(
                              (d) => d.type == entry.key,
                            );
                            final document = matches.isEmpty
                                ? null
                                : matches.first;
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(entry.value),
                              subtitle: Text(
                                document == null
                                    ? 'Not uploaded'
                                    : [
                                        _status(document.status),
                                        ?_expiry(document),
                                        if (document.rejectionReason != null)
                                          document.rejectionReason!,
                                      ].join('\n'),
                              ),
                              trailing: _sending == entry.key
                                  ? const SizedBox.square(
                                      dimension: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : TextButton(
                                      onPressed: _sending == null
                                          ? () => _sendDocument(entry.key)
                                          : null,
                                      child: Text(
                                        document == null
                                            ? 'Add photo'
                                            : 'Replace',
                                      ),
                                    ),
                              onTap: document == null
                                  ? null
                                  : () => showDialog<void>(
                                      context: context,
                                      builder: (_) => _DocumentViewer(
                                        repository: repository,
                                        document: document,
                                      ),
                                    ),
                            );
                          },
                        ),
                      const SizedBox(height: AppSpacing.sm),
                      OutlinedButton.icon(
                        onPressed: _reload,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh records'),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

/// Asks the phone for one photo. Replaced in tests.
final documentPhotoProvider =
    Provider<Future<Uint8List?> Function(ImageSource)>(
      (ref) => (source) async {
        final file = await ImagePicker().pickImage(
          source: source,
          maxWidth: 2000,
          imageQuality: 85,
        );
        return file?.readAsBytes();
      },
    );

String? _expiry(DriverDocument document) {
  final date = document.expiresOn;
  if (date == null) return null;
  final day =
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
  return (document.daysLeft(DateTime.now()) ?? 0) < 0
      ? 'Expired $day'
      : 'Valid until $day';
}

String _status(String value) => switch (value) {
  'approved' => 'Approved',
  'pending' || 'pending_review' => 'Pending review',
  'rejected' => 'Rejected',
  'suspended' => 'Suspended',
  'unverified' => 'Not verified',
  _ => 'Status unavailable',
};

class _RecordField extends StatelessWidget {
  const _RecordField(this.label, this.value);
  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    subtitle: Text(
      value == null || value!.trim().isEmpty ? 'Not recorded' : value!,
    ),
  );
}

class _DocumentViewer extends StatefulWidget {
  const _DocumentViewer({required this.repository, required this.document});
  final DriverDocumentsRepository repository;
  final DriverDocument document;

  @override
  State<_DocumentViewer> createState() => _DocumentViewerState();
}

class _DocumentViewerState extends State<_DocumentViewer> {
  late Future<Uint8List> _bytes;
  MemoryImage? _image;

  @override
  void initState() {
    super.initState();
    _bytes = widget.repository.loadDocument(widget.document.id);
  }

  void _retry() {
    _evict();
    setState(() {
      _bytes = widget.repository.loadDocument(widget.document.id);
    });
  }

  void _evict() {
    final image = _image;
    _image = null;
    if (image != null) unawaited(image.evict());
  }

  @override
  void dispose() {
    _evict();
    super.dispose();
  }

  Widget _error() => Align(
    alignment: Alignment.topCenter,
    child: EmptyStateCard(
      icon: Icons.broken_image_outlined,
      title: 'Could not open this document',
      message:
          'Try again. If it still fails, ask your LGU/TODA office to check the uploaded image.',
      actionLabel: 'Retry',
      onAction: _retry,
    ),
  );

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.document.label),
        leading: IconButton(
          tooltip: 'Close document',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: FutureBuilder<Uint8List>(
          future: _bytes,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError || !snapshot.hasData) return _error();
            if (String.fromCharCodes(snapshot.data!.take(4)) == '%PDF') {
              return const Align(
                alignment: Alignment.topCenter,
                child: EmptyStateCard(
                  icon: Icons.picture_as_pdf_outlined,
                  title: 'Saved as a PDF',
                  message:
                      'Your LGU/TODA office scanned this document as a PDF file. It is on record, but the app can only show photos.',
                ),
              );
            }
            _image ??= MemoryImage(snapshot.data!);
            return Center(
              child: InteractiveViewer(
                maxScale: 5,
                child: Image(
                  image: _image!,
                  semanticLabel: widget.document.label,
                  errorBuilder: (_, _, _) => _error(),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}
