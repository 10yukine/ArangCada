import 'package:arangcada/data/repositories/expiry_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2026, 12, 26);
  DateTime? read(String text) => findExpiryDate(text, today);

  test('a license: birth date and expiry date near their labels', () {
    expect(
      read(
        'REPUBLIC OF THE PHILIPPINES\nDRIVER\'S LICENSE\n'
        'Nationality Sex Date of Birth Weight\nPHL M 1994/03/14 65\n'
        'License No. Expiration Date Agency Code\nN01-12-123456 2028/03/14 N01',
      ),
      DateTime(2028, 3, 14),
    );
  });

  test('dates written out, with the day on either side', () {
    expect(read('Valid until December 31, 2027'), DateTime(2027, 12, 31));
    expect(read('VALIDITY: 05 MAR 2028'), DateTime(2028, 3, 5));
    expect(read('Expiry Sept. 9 2027'), DateTime(2027, 9, 9));
    expect(read('valid up to\n1/31/2027'), DateTime(2027, 1, 31));
    expect(read('EXPIRES 31-01-2027'), DateTime(2027, 1, 31));
  });

  test('an expired paper is read too, so the driver can be told', () {
    expect(read('Expiration Date 2025-06-01'), DateTime(2025, 6));
  });

  test('without a label only a single date ahead counts', () {
    expect(read('Issued 01/05/2026\n01/05/2029'), DateTime(2029, 1, 5));
    expect(read('01/05/2028\n01/05/2029'), isNull);
    expect(read('Issued 01/05/2026'), isNull);
  });

  test('the nearest date wins over a later one for something else', () {
    expect(
      read(
        'REGISTRATION VALID UNTIL 05/31/2027\nINSURANCE COC\n'
        'POLICY PERIOD 06/01/2027 TO 06/01/2028',
      ),
      DateTime(2027, 5, 31),
    );
    expect(
      read('Expiration Date\nAgency\n2003/05/06\nM 65\n2032/10/04'),
      DateTime(2032, 10, 4),
    );
    expect(read('Expiration Date\nBirth 2003/05/06'), isNull);
  });

  test('nothing is made up from noise', () {
    expect(read(''), isNull);
    expect(read('Expiration Date 2028/02/30'), isNull);
    expect(read('Plate 2027 12345 Engine 20271234'), isNull);
  });
}
