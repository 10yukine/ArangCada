import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Reads the expiry date off a photo of a licence or an OR/CR, on the phone
/// itself: the photo goes nowhere for this. Null when it finds none. The driver
/// always checks the date before anything is sent, and the LGU checks it again.
Future<DateTime?> readExpiryDate(Uint8List photo) async {
  if (kIsWeb || !Platform.isAndroid) return null;
  final reader = TextRecognizer(script: TextRecognitionScript.latin);
  Directory? folder;
  try {
    // The reader takes a file, not bytes.
    folder = await Directory.systemTemp.createTemp('expiry');
    final file = File('${folder.path}/photo');
    await file.writeAsBytes(photo);
    final text = await reader
        .processImage(InputImage.fromFilePath(file.path))
        .timeout(const Duration(seconds: 8));
    return findExpiryDate(text.text, DateTime.now());
  } catch (_) {
    return null; // the driver types it, as before
  } finally {
    await reader.close().catchError((_) {});
    await folder?.delete(recursive: true).catchError((_) => folder!);
  }
}

const _months = [
  'jan',
  'feb',
  'mar',
  'apr',
  'may',
  'jun',
  'jul',
  'aug',
  'sep',
  'oct',
  'nov',
  'dec',
];

final _label = RegExp(
  r'expir|valid\s*(until|thru|through|up\s*to|to\b)|validity',
  caseSensitive: false,
);
final _yearFirst = RegExp(r'\b(20\d\d)[/\-. ](\d{1,2})[/\-. ](\d{1,2})\b');
final _yearLast = RegExp(r'\b(\d{1,2})[/\-. ](\d{1,2})[/\-. ](20\d\d)\b');
final _monthName = RegExp(
  '\\b(?:(\\d{1,2})[ .\\-]*)?(${_months.join('|')})[a-z]*[ .\\-]*(\\d{1,2})?[ ,.\\-]+(20\\d\\d)\\b',
  caseSensitive: false,
);

/// The expiry date in [text], or null when it isn't clear which one it is.
///
/// The date nearest to words like "Expiration date" or "Valid until" wins, and
/// one still ahead wins over one that has passed, because a birth date or an
/// issue date may stand beside it. Without such words only a date that is the
/// single one still ahead counts.
@visibleForTesting
DateTime? findExpiryDate(String text, DateTime today) {
  final lines = text.split('\n');
  DateTime? near(bool Function(DateTime) wanted) {
    // The value is often printed under its label, so the label's own line
    // first, then the next two.
    for (var below = 0; below < 3; below++) {
      final dates = [
        for (final (index, line) in lines.indexed)
          if (index >= below && _label.hasMatch(lines[index - below]))
            ..._dates(line).where(wanted),
      ];
      if (dates.isNotEmpty) {
        return dates.reduce((a, b) => a.isAfter(b) ? a : b);
      }
    }
    return null;
  }

  final ahead = {
    for (final date in _dates(text))
      if (date.isAfter(today)) date,
  };
  // Too long ago is a birth date, not an old expiry date.
  final oldest = DateTime(today.year - 10, today.month, today.day);
  return near((date) => !date.isBefore(today)) ??
      (ahead.length == 1 ? ahead.single : null) ??
      near((date) => date.isAfter(oldest));
}

Iterable<DateTime> _dates(String text) sync* {
  for (final match in _yearFirst.allMatches(text)) {
    yield* _date(match[1], match[2], match[3]);
  }
  for (final match in _yearLast.allMatches(text)) {
    // Month first, as on Philippine papers, unless that cannot be.
    final monthFirst = int.parse(match[1]!) <= 12;
    yield* _date(
      match[3],
      monthFirst ? match[1] : match[2],
      monthFirst ? match[2] : match[1],
    );
  }
  for (final match in _monthName.allMatches(text)) {
    final month = _months.indexOf(match[2]!.toLowerCase()) + 1;
    yield* _date(match[4], '$month', match[3] ?? match[1]);
  }
}

/// Nothing for a date that does not exist, like February 30.
Iterable<DateTime> _date(String? year, String? month, String? day) sync* {
  if (year == null || month == null || day == null) return;
  final date = DateTime(int.parse(year), int.parse(month), int.parse(day));
  if (date.month == int.parse(month) && date.day == int.parse(day)) yield date;
}
