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
