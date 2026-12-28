import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:flutter_test/flutter_test.dart';

// The offer countdown must not depend on the phone's clock agreeing with
// the server: accept_by is updated_at + 30 s on the server's clock.
void main() {
  const assigned = '2026-12-28T02:00:00Z';
  const acceptBy = '2026-12-28T02:00:30Z';

  test('a late offer only shows its remaining server window', () {
    final seen = DateTime.utc(2026, 12, 28, 2, 1, 20);
    expect(
      offerSecondsLeft(
        acceptBy: acceptBy,
        assignedAt: assigned,
        seenAt: seen,
        now: seen,
        serverNow: DateTime.utc(2026, 12, 28, 2, 0, 20),
      ),
      10,
    );
  });

  test('a phone running a minute fast still shows the full window', () {
    final seen = DateTime.utc(2026, 12, 28, 2, 1, 0); // server 02:00:00
    expect(
      offerSecondsLeft(
        acceptBy: acceptBy,
        assignedAt: assigned,
        seenAt: seen,
        now: seen,
      ),
      30,
    );
    expect(
      offerSecondsLeft(
        acceptBy: acceptBy,
        assignedAt: assigned,
        seenAt: seen,
        now: seen.add(const Duration(seconds: 12)),
      ),
      18,
    );
  });

  test('a phone running slow does not show more than the window', () {
    final seen = DateTime.utc(2026, 12, 28, 1, 58, 0); // two minutes slow
    expect(
      offerSecondsLeft(
        acceptBy: acceptBy,
        assignedAt: assigned,
        seenAt: seen,
        now: seen.add(const Duration(seconds: 31)),
      ),
      0,
    );
  });

  test('without the arrival time the phone clock is the fallback', () {
    expect(
      offerSecondsLeft(
        acceptBy: acceptBy,
        assignedAt: assigned,
        seenAt: null,
        now: DateTime.utc(2026, 12, 28, 2, 0, 20),
      ),
      10,
    );
    expect(
      offerSecondsLeft(
        acceptBy: null,
        assignedAt: null,
        seenAt: null,
        now: DateTime.utc(2026),
      ),
      30,
    );
  });
}
