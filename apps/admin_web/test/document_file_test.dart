import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:arangcada_admin/document_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Uint8List _file(List<int> head, [int length = 64]) =>
    Uint8List(length)..setAll(0, head);

final _jpeg = _file(const [0xFF, 0xD8, 0xFF, 0xE0]);
final _pdf = _file('%PDF-1.7'.codeUnits);
final _heic = _file([0, 0, 0, 24, ...'ftypheic'.codeUnits]);

Future<Uint8List?> _cannotOpen(Uint8List _, String _) async => null;

void main() {
  test('the console may read back a file the person picked', () {
    // Without blob: here the browser refuses the read, every upload fails and
    // no request is ever sent (Oct to Dec 2026).
    final headers = File('web/_headers').readAsStringSync();
    final connect = RegExp(r'connect-src ([^;]*);').firstMatch(headers)![1]!;
    expect(connect.split(' '), contains('blob:'));
  });

  test('a file is known by its contents, not its name', () {
    expect(DocumentKind.of(_jpeg), DocumentKind.jpeg);
    expect(DocumentKind.of(_pdf), DocumentKind.pdf);
    expect(DocumentKind.of(_heic), DocumentKind.heic);
    expect(DocumentKind.of(_file('MZ'.codeUnits)), isNull);
    expect(DocumentKind.of(Uint8List(0)), isNull);
  });

  test('wider image kinds are identified from bytes', () {
    final formats = <(List<int>, String, String)>[
      ('GIF87a'.codeUnits, 'gif', 'image/gif'),
      ('GIF89a'.codeUnits, 'gif', 'image/gif'),
      ('BM'.codeUnits, 'bmp', 'image/bmp'),
      ([0x49, 0x49, 0x2a, 0], 'tiff', 'image/tiff'),
      ([0x4d, 0x4d, 0, 0x2a], 'tiff', 'image/tiff'),
      ([0, 0, 0, 24, ...'ftyphevx'.codeUnits], 'heic', 'image/heic'),
      ([0, 0, 0, 24, ...'ftypmif1'.codeUnits], 'heif', 'image/heif'),
      ([0, 0, 0, 24, ...'ftypmsf1'.codeUnits], 'heif', 'image/heif'),
      ([0, 0, 0, 24, ...'ftypavif'.codeUnits], 'avif', 'image/avif'),
      ([0, 0, 0, 24, ...'ftypavis'.codeUnits], 'avif', 'image/avif'),
    ];
    for (final (signature, extension, contentType) in formats) {
      final kind = DocumentKind.of(_file(signature));
      expect(kind?.extension, extension, reason: contentType);
      expect(kind?.contentType, contentType);
    }
    expect(DocumentKind.of(_file('GIFx9a'.codeUnits)), isNull);
    expect(
      DocumentKind.of(_file([0, 0, 0, 24, ...'ftypmp42'.codeUnits])),
      isNull,
    );
    expect(DocumentKind.of(_file('<svg/>'.codeUnits)), isNull);
  });

  test('additional decodable photos use the same JPEG preparation', () async {
    final gif = _file('GIF89a'.codeUnits);
    final photo = await prepareDocument(
      gif,
      shrink: (bytes, type) async {
        expect(bytes, same(gif));
        expect(type, 'image/gif');
        return _jpeg;
      },
    );
    expect(photo.kind, DocumentKind.jpeg);
    expect(photo.bytes, same(_jpeg));
    final tiff = _file([0x49, 0x49, 0x2a, 0]);
    final original = await prepareDocument(tiff, shrink: _cannotOpen);
    expect(original.kind.contentType, 'image/tiff');
    expect(original.bytes, same(tiff));
    final heif = _file([0, 0, 0, 24, ...'ftypmif1'.codeUnits]);
    await expectLater(
      prepareDocument(heif, shrink: _cannotOpen),
      throwsA(
        isA<DocumentFileException>().having(
          (e) => e.message,
          'message',
          contains('HEIC'),
        ),
      ),
    );
    final oversized = _file('GIF89a'.codeUnits, maxDocumentBytes + 1);
    final smaller = await prepareDocument(
      oversized,
      shrink: (_, _) async => _jpeg,
    );
    expect(smaller.bytes, same(_jpeg));
    await expectLater(
      prepareDocument(oversized, shrink: _cannotOpen),
      throwsA(isA<DocumentFileException>()),
    );
  });
  test('a photo is sent as a JPEG and a PDF is sent untouched', () async {
    final photo = await prepareDocument(
      _file(const [0x89, 0x50, 0x4E, 0x47]),
      shrink: (_, type) async {
        expect(type, 'image/png');
        return _jpeg;
      },
    );
    expect(photo.kind, DocumentKind.jpeg);
    final pdf = await prepareDocument(
      _pdf,
      shrink: (_, _) => fail('a PDF is not redrawn'),
    );
    expect(pdf.kind, DocumentKind.pdf);
    expect(pdf.bytes, same(_pdf));
  });

  test('files that cannot be sent say what to do instead', () async {
    Future<String> refusal(Uint8List bytes) async {
      try {
        await prepareDocument(bytes, shrink: _cannotOpen);
        return 'accepted';
      } on DocumentFileException catch (error) {
        return error.message;
      }
    }

    expect(await refusal(Uint8List(0)), contains('empty'));
    expect(await refusal(_file('MZ'.codeUnits)), contains('JPG, PNG or PDF'));
    expect(await refusal(_heic), contains('HEIC'));
    expect(
      await refusal(_file('%PDF'.codeUnits, maxDocumentBytes + 1)),
      contains('10 MB'),
    );
    expect(await refusal(_jpeg), 'accepted');
  });

  test('each failure has its own words', () {
    expect(
      uploadFailureMessage(
        const StorageException('Payload too large', statusCode: '413'),
      ),
      contains('10 MB'),
    );
    expect(
      uploadFailureMessage(
        const StorageException(
          'mime type application/octet-stream is not supported',
          statusCode: '415',
        ),
      ),
      contains('JPG, PNG or PDF'),
    );
    expect(
      uploadFailureMessage(
        const StorageException(
          'new row violates row-level security policy',
          statusCode: '403',
        ),
      ),
      contains('your TODA'),
    );
    expect(
      uploadFailureMessage(const AuthException('expired')),
      contains('Sign in again'),
    );
    expect(
      uploadFailureMessage(TimeoutException('slow')),
      contains('connection'),
    );
  });
}
