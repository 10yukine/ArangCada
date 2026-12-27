import 'dart:typed_data';

class DriverDocument {
  const DriverDocument({
    required this.id,
    required this.type,
    required this.status,
    this.rejectionReason,
    this.expiresOn,
  });

  final String id;
  final String type;
  final String status;
  final String? rejectionReason;

  /// The date printed on the document, or null when it has none on record.
  final DateTime? expiresOn;

  /// A driver cannot work without these; the server keeps the same list.
  static const required = [
    'drivers_license',
    'mtop_franchise',
    'toda_membership',
    'or_cr',
  ];

  /// The server asks for an expiry date on these.
  static const dated = {'drivers_license', 'or_cr'};

  /// Whole days left, negative once it has expired. Null without a date.
  int? daysLeft(DateTime today) => expiresOn
      ?.difference(DateTime(today.year, today.month, today.day))
      .inDays;

  static const labels = {
    'drivers_license': 'Driver’s licence',
    'mtop_franchise': 'MTOP / franchise permit',
    'toda_membership': 'TODA membership endorsement',
    'or_cr': 'Vehicle OR / CR registration',
    'barangay_clearance': 'Barangay clearance (optional)',
    'vehicle_photo': 'Vehicle photo (optional)',
  };
  String get label => labels[type] ?? 'Driver document';
}

class DriverRecords {
  const DriverRecords({
    required this.status,
    required this.documents,
    this.uploadsAvailable = true,
    this.toda,
    this.bodyNumber,
    this.plateNumber,
    this.licenceExpiresOn,
    this.rejectionReason,
  });

  final String status;
  final String? toda;
  final String? bodyNumber;
  final String? plateNumber;
  final String? licenceExpiresOn;
  final String? rejectionReason;
  final List<DriverDocument> documents;
  final bool uploadsAvailable;

  /// How many days before an expiry the driver is told about it.
  static const expiryNotice = 30;

  /// The one thing the driver should do about their papers next, most pressing
  /// first, or null when every required document is approved and in date.
  ({PaperworkStep step, int count, DriverDocument? document})? nextStep(
    DateTime today,
  ) {
    final sent = {for (final document in documents) document.type: document};
    final held = [for (final type in DriverDocument.required) ?sent[type]];
    final missing = DriverDocument.required.length - held.length;
    Iterable<DriverDocument> approvedWithin(int days) => held.where(
      (d) => d.status == 'approved' && (d.daysLeft(today) ?? days + 1) <= days,
    );
    final back = held.where((d) => d.status == 'rejected');
    if (back.isNotEmpty) {
      return (
        step: PaperworkStep.sentBack,
        count: back.length,
        document: back.first,
      );
    }
    final expired = approvedWithin(-1);
    if (expired.isNotEmpty) {
      return (
        step: PaperworkStep.expired,
        count: expired.length,
        document: expired.first,
      );
    }
    if (missing > 0) {
      return (step: PaperworkStep.toSend, count: missing, document: null);
    }
    final expiring = approvedWithin(expiryNotice);
    if (expiring.isNotEmpty) {
      return (
        step: PaperworkStep.expiring,
        count: expiring.length,
        document: expiring.first,
      );
    }
    final waiting = held.where((d) => d.status == 'pending').length;
    if (waiting > 0) {
      return (step: PaperworkStep.waiting, count: waiting, document: null);
    }
    return null;
  }
}

enum PaperworkStep { sentBack, expired, toSend, expiring, waiting }

/// A document that was not accepted, in words meant for the driver.
class DriverDocumentException implements Exception {
  const DriverDocumentException(this.message);
  final String message;
}

abstract class DriverDocumentsRepository {
  Future<DriverRecords?> load();

  /// Return image bytes only; paths and signed URLs stay inside the transport.
  Future<Uint8List> loadDocument(String documentId);

  /// Sends in or replaces one document. It waits for an LGU/TODA review; it is
  /// never approved by being sent.
  Future<void> submit({
    required String type,
    required Uint8List bytes,
    DateTime? expiresOn,
  });
}
