import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' show ClientException;
import 'package:image_picker/image_picker.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../core/widgets/empty_state_card.dart';
import '../../core/widgets/resizable_modal_sheet.dart';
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
  String? _sending;
  (DriverDocumentsRepository, String?)? _loadedFor;

  void _reload() => ref.invalidate(driverRecordsProvider);

  void _say(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  /// Photo or PDF first, then the date on it, then send. Backing out of
  /// either step sends nothing.
  Future<void> _sendDocument(String type) async {
    final repository = ref.read(driverDocumentsRepositoryProvider);
    if (repository == null || _sending != null) return;
    final owner = ref.read(demoStateProvider).currentUser?.email;
    bool canSend() {
      if (!mounted ||
          _sending != null ||
          !identical(ref.read(driverDocumentsRepositoryProvider), repository)) {
        return false;
      }
      final user = ref.read(demoStateProvider).currentUser;
      final current = ref.read(driverRecordsProvider);
      return user?.role == DemoRole.driver &&
          user?.email == owner &&
          !current.hasError &&
          !current.isLoading &&
          current.value?.uploadsAvailable == true;
    }

    final source = await showResizableSheet<_DocumentSource>(
      context: context,
      resting: .45,
      minimum: .3,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              subtitle: const Text('Lay it flat and keep all four corners in.'),
              onTap: () => Navigator.pop(sheet, _DocumentSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(sheet, _DocumentSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('Choose a PDF file'),
              subtitle: const Text('A scan from your phone, up to 10 MB.'),
              onTap: () => Navigator.pop(sheet, _DocumentSource.pdf),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
        ),
      ),
    );
    if (source == null || !canSend()) return;
    final isPdf = source == _DocumentSource.pdf;
    Uint8List? bytes;
    try {
      bytes = isPdf
          ? await ref.read(documentPdfProvider)()
          : await ref.read(documentPhotoProvider)(
              source == _DocumentSource.camera
                  ? ImageSource.camera
                  : ImageSource.gallery,
            );
    } catch (_) {
      if (mounted) {
        _say(
          isPdf
              ? 'Could not open your files.'
              : 'Could not open the camera or gallery.',
        );
      }
      return;
    }
    if (bytes == null || !mounted || !canSend()) return;
    DateTime? expiresOn;
    if (DriverDocument.dated.contains(type)) {
      // Shows the card as busy while the photo is read.
      setState(() => _sending = type);
      DateTime? read;
      try {
        // The text reader works on photos only. A PDF's date is typed in.
        if (!isPdf) read = await ref.read(expiryReaderProvider)(bytes);
      } catch (_) {
        // Reading the date is optional. Ask the driver to enter it manually.
      }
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
            ? 'The date on this document has passed. Is it the renewed one?'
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
    // The camera or date picker may have outlived the signed-in session.
    if (!canSend()) return;
    setState(() => _sending = type);
    try {
      await repository.submit(type: type, bytes: bytes, expiresOn: expiresOn);
      if (!mounted) return;
      _say('Sent. Your LGU/TODA office will review it.');
      _reload();
    } on DriverDocumentException catch (error) {
      if (mounted) _say(error.message);
    } catch (_) {
      if (mounted) {
        _say('Refresh records to check whether your file was saved.');
      }
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  Future<void> _showDocument(
    DriverDocumentsRepository repository,
    DriverDocument document,
  ) async {
    final replace = await showResizableSheet<bool>(
      context: context,
      resting: .83,
      minimum: .53,
      fillBody: true,
      builder: (_) => _DocumentViewer(
        repository: repository,
        document: document,
        allowReplace: _sending == null,
      ),
    );
    if (!mounted || replace != true) return;
    // Closing the sheet takes time. Recheck current permissions instead of
    // trusting the availability of the button when the sheet was opened.
    final current = ref.read(driverRecordsProvider);
    if (ref.read(demoStateProvider).currentUser?.role != DemoRole.driver ||
        !identical(ref.read(driverDocumentsRepositoryProvider), repository) ||
        current.hasError ||
        current.isLoading ||
        current.value?.uploadsAvailable != true ||
        current.value?.documents.any((d) => d.id == document.id) != true ||
        _sending != null) {
      return;
    }
    await _sendDocument(document.type);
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
            ? const EmptyStateCard(
                fullPage: true,
                icon: Icons.description_outlined,
                title: 'Records unavailable',
                message:
                    'Sign in with your registered driver account to view LGU/TODA records. Demo accounts have no uploaded documents.',
              )
            : _recordsView(repository),
      ),
    );
  }

  Widget _recordsView(DriverDocumentsRepository repository) {
    final snapshot = ref.watch(driverRecordsProvider);
    final transient =
        snapshot.error is TimeoutException ||
        snapshot.error is SocketException ||
        snapshot.error is ClientException;
    // Only retain prior data for a temporary transport failure during refresh.
    // A denied or changed session must never fall back to old records.
    final source = (
      repository,
      ref.watch(demoStateProvider).currentUser?.email,
    );
    if (snapshot.hasError && !transient) {
      _loadedFor = null;
    } else if (!snapshot.isLoading && !snapshot.hasError) {
      _loadedFor = source;
    }
    final records = _loadedFor == source ? snapshot.value : null;
    if (snapshot.isLoading && records == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (snapshot.hasError && records == null) {
      return EmptyStateCard(
        fullPage: true,
        icon: Icons.cloud_off,
        title: 'Records temporarily unavailable',
        message: 'Try again later or contact your LGU/TODA office.',
        actionLabel: 'Retry',
        onAction: _reload,
      );
    }

    if (records == null) {
      return EmptyStateCard(
        fullPage: true,
        icon: Icons.description_outlined,
        title: 'No driver records yet',
        message: 'Contact your LGU/TODA office to check your registration.',
        actionLabel: 'Refresh',
        onAction: _reload,
      );
    }
    // Keep the first record of each type, just as the viewer and upload flow do.
    final byType = <String, DriverDocument>{};
    for (final document in records.documents) {
      byType.putIfAbsent(document.type, () => document);
    }
    final required = DriverDocument.required;
    final onFile = required.where(byType.containsKey).length;
    final optional = DriverDocument.labels.keys.where(
      (type) => !required.contains(type),
    );
    final filedExtras = optional.where(byType.containsKey).toList();
    final missingExtras = optional
        .where((type) => !byType.containsKey(type))
        .toList();

    Widget documentRow(String type) {
      final document = byType[type];
      final action = _sending == type
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : document != null
          ? TextButton(
              onPressed: () => _showDocument(repository, document),
              child: const Text('Show'),
            )
          : !records.uploadsAvailable || snapshot.hasError
          ? null
          : TextButton(
              onPressed: _sending == null && !snapshot.isLoading
                  ? () => _sendDocument(type)
                  : null,
              child: const Text('Add photo or PDF'),
            );
      // On compact screens reserve the whole text column for the label and
      // office note; don't squeeze them between a trailing button and padding.
      return LayoutBuilder(
        builder: (context, constraints) {
          final stacked =
              constraints.maxWidth < 350 ||
              MediaQuery.textScalerOf(context).scale(16) > 20;
          final details = document == null
              ? 'Not uploaded'
              : [
                  _status(document.status),
                  ?_expiry(document),
                  if (document.rejectionReason?.trim().isNotEmpty == true)
                    document.rejectionReason!,
                ].join('\n');
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
            ),
            title: Text(DriverDocument.labels[type]!),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(details), if (stacked && action != null) action],
            ),
            trailing: stacked || action == null
                ? (document != null && action == null
                      ? const Icon(Icons.chevron_right)
                      : null)
                : action,
            onTap: document == null
                ? null
                : () => _showDocument(repository, document),
          );
        },
      );
    }

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        if (snapshot.isLoading) const LinearProgressIndicator(),
        if (snapshot.hasError) ...[
          const Text(
            'Showing the last records you viewed. Refresh before making changes.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: snapshot.isLoading ? null : _reload,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ),
        ],
        _Panel(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  children: [
                    Semantics(
                      header: true,
                      child: Text('Registration', style: AppTypography.h2),
                    ),
                    _RegistrationBadge(records.status),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                if (records.rejectionReason?.trim().isNotEmpty == true)
                  _RecordField('Review note', records.rejectionReason),
                _RecordField('TODA', records.toda),
                _RecordField('Plate number', records.plateNumber),
                if (records.licenceExpiresOn != null)
                  _RecordField('Licence expiry', records.licenceExpiresOn),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Registration details'),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    _RecordField('Body number', records.bodyNumber),
                    if (records.licenceExpiresOn == null)
                      const _RecordField('Licence expiry', null),
                    if (byType.containsKey('mtop_franchise'))
                      const _RecordField(
                        'MTOP / franchise number',
                        'See your uploaded franchise permit below.',
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Semantics(
          header: true,
          child: Text('Required documents', style: AppTypography.h2),
        ),
        Text(
          '$onFile of ${required.length} on file',
          style: AppTypography.label.copyWith(color: AppColors.primaryText),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          snapshot.hasError
              ? 'These document details may be out of date.'
              : records.uploadsAvailable
              ? 'Send a photo or PDF for LGU/TODA review, or bring the document to your office.'
              : 'Tap a document to view it. Bring new or replacement documents to your LGU/TODA office.',
          style: AppTypography.bodySm,
        ),
        if (records.documents.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: AppSpacing.xs),
            child: Text('No documents have been uploaded yet.'),
          ),
        const SizedBox(height: AppSpacing.xs),
        _Panel(
          child: Column(
            children: [
              for (final type in required) ...[
                if (type != required.first) const Divider(height: 1),
                documentRow(type),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        // An existing optional document may carry a rejection or expiry.
        // Only hide empty slots; all filed items stay directly accessible.
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (filedExtras.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sm,
                    AppSpacing.sm,
                    AppSpacing.sm,
                    0,
                  ),
                  child: Semantics(
                    header: true,
                    child: Text('Optional documents', style: AppTypography.h2),
                  ),
                ),
                for (final type in filedExtras) documentRow(type),
              ],
              if (missingExtras.isNotEmpty)
                ExpansionTile(
                  title: Text(
                    filedExtras.isEmpty
                        ? 'Optional documents'
                        : 'Other optional documents',
                  ),
                  subtitle: Text(
                    filedExtras.isEmpty
                        ? 'None on file'
                        : '${missingExtras.length} not on file',
                  ),
                  tilePadding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    for (final type in missingExtras) documentRow(type),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          onPressed: snapshot.isLoading || _sending != null ? null : _reload,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh records'),
        ),
      ],
    );
  }
}

enum _DocumentSource { camera, gallery, pdf }

/// Asks the phone for one PDF file. Null when the driver backs out.
/// Replaced in tests.
final documentPdfProvider = Provider<Future<Uint8List?> Function()>(
  (ref) => () async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'PDF',
          extensions: ['pdf'],
          mimeTypes: ['application/pdf'],
          uniformTypeIdentifiers: ['com.adobe.pdf'],
        ),
      ],
    );
    return file?.readAsBytes();
  },
);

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

class _RegistrationBadge extends StatelessWidget {
  const _RegistrationBadge(this.status);
  final String status;

  @override
  Widget build(BuildContext context) {
    final (fill, ink) = switch (status) {
      'approved' => (AppColors.greenFill, AppColors.greenDark),
      'pending' ||
      'pending_review' => (AppColors.amberFill, AppColors.amberText),
      'suspended' || 'rejected' => (AppColors.dangerFill, AppColors.dangerDark),
      _ => (AppColors.neutralFill, AppColors.textSecondary),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xxs,
        ),
        child: Text(
          _status(status),
          semanticsLabel: 'Registration status: ${_status(status)}',
          style: AppTypography.label.copyWith(color: ink),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.surface,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: AppColors.border),
      borderRadius: BorderRadius.circular(AppRadii.card),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class _RecordField extends StatelessWidget {
  const _RecordField(this.label, this.value);
  final String label;
  final String? value;

  /// A value longer than this reads better under its label than squeezed
  /// into half the row (a review note, a long TODA name on a 320 dp phone).
  static const stackAfter = 32;

  @override
  Widget build(BuildContext context) {
    final text = value == null || value!.trim().isEmpty
        ? 'Not recorded'
        : value!;
    final valueStyle = AppTypography.bodySm.copyWith(
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: text.length > stackAfter
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppTypography.bodySm),
                const SizedBox(height: AppSpacing.xxs),
                Text(text, style: valueStyle),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(label, style: AppTypography.bodySm)),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    text,
                    textAlign: TextAlign.end,
                    style: valueStyle,
                  ),
                ),
              ],
            ),
    );
  }
}

class _DocumentViewer extends ConsumerStatefulWidget {
  const _DocumentViewer({
    required this.repository,
    required this.document,
    required this.allowReplace,
  });
  final DriverDocumentsRepository repository;
  final DriverDocument document;
  final bool allowReplace;

  @override
  ConsumerState<_DocumentViewer> createState() => _DocumentViewerState();
}

class _DocumentViewerState extends ConsumerState<_DocumentViewer> {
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

  Widget _error() => EmptyStateCard(
    fullPage: true,
    icon: Icons.broken_image_outlined,
    title: 'Could not open this document',
    message:
        'Try again. If it still fails, ask your LGU/TODA office to check the uploaded image.',
    actionLabel: 'Retry',
    onAction: _retry,
  );

  Widget _preview() => FutureBuilder<Uint8List>(
    future: _bytes,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError || !snapshot.hasData) return _error();
      if (String.fromCharCodes(snapshot.data!.take(4)) == '%PDF') {
        return const EmptyStateCard(
          fullPage: true,
          icon: Icons.picture_as_pdf_outlined,
          title: 'Saved as a PDF',
          message:
              'This document is on record as a PDF file. The app can only preview photos.',
        );
      }
      _image ??= MemoryImage(snapshot.data!);
      return Center(
        child: InteractiveViewer(
          maxScale: 5,
          child: Image(
            image: _image!,
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.contain,
            semanticLabel: widget.document.label,
            errorBuilder: (_, _, _) => _error(),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(driverRecordsProvider);
    final transient =
        snapshot.error is TimeoutException ||
        snapshot.error is SocketException ||
        snapshot.error is ClientException;
    final current = snapshot.value;
    final ownsRecord =
        ref.watch(demoStateProvider).currentUser?.role == DemoRole.driver &&
        identical(
          ref.watch(driverDocumentsRepositoryProvider),
          widget.repository,
        ) &&
        (!snapshot.hasError || transient) &&
        current?.documents.any((d) => d.id == widget.document.id) == true;
    final canReplace =
        widget.allowReplace &&
        ownsRecord &&
        !snapshot.hasError &&
        !snapshot.isLoading &&
        current?.uploadsAvailable == true;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.document.label,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Close document',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            if (ownsRecord) ...[
              const SizedBox(height: AppSpacing.xs),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  child: ColoredBox(
                    color: AppColors.inputFill,
                    child: _preview(),
                  ),
                ),
              ),
              if (canReplace) ...[
                const SizedBox(height: AppSpacing.sm),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Replace'),
                ),
              ],
            ] else
              const Expanded(
                child: EmptyStateCard(
                  fullPage: true,
                  icon: Icons.description_outlined,
                  title: 'Document unavailable',
                  message: 'Close this sheet and refresh your records.',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
