import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const calculator = FareCalculator();

  FareQuote quote({
    required double distanceMeters,
    RideType rideType = RideType.pooling,
    int passengerCount = 1,
    DiscountClass discountClass = DiscountClass.full,
  }) {
    return calculator.quote(
      distanceMeters: distanceMeters,
      rideType: rideType,
      passengerCount: passengerCount,
      discountClass: discountClass,
    );
  }

  group('started-kilometre boundaries', () {
    const cases = <(double, int)>[
      (0, 2),
      (2000, 2),
      (2000.001, 3),
      (2001, 3),
      (2999.999, 3),
      (3000, 3),
      (3000.001, 4),
      (19999.999, 20),
      (20000, 20),
      (20000.001, 21),
      (21000, 21),
      (21000.001, 22),
    ];

    for (final (distance, expectedKm) in cases) {
      test('$distance m bills the $expectedKm km row', () {
        expect(quote(distanceMeters: distance).chargeableKm, expectedKm);
      });
    }
  });

  test('20000.001 m extrapolates all four fare tables exactly', () {
    expect(quote(distanceMeters: 20000.001).unitFareCentavos, 5300);
    expect(
      quote(
        distanceMeters: 20000.001,
        discountClass: DiscountClass.discounted,
      ).unitFareCentavos,
      4260,
    );
    expect(
      quote(
        distanceMeters: 20000.001,
        rideType: RideType.special,
      ).unitFareCentavos,
      21200,
    );
    expect(
      quote(
        distanceMeters: 20000.001,
        rideType: RideType.special,
        discountClass: DiscountClass.discounted,
      ).unitFareCentavos,
      16940,
    );
  });

  test('special base is P60 per trip for 1, 2, and 3 passengers', () {
    for (final passengerCount in [1, 2, 3]) {
      final result = quote(
        distanceMeters: 2000,
        rideType: RideType.special,
        passengerCount: passengerCount,
      );
      expect(result.unitFareCentavos, 6000);
      expect(result.partyTotalCentavos, 6000);
      expect(result.farePerPassengerCentavos, isNull);
    }
  });

  test('pooling for 3 passengers is 3x the per-passenger fare', () {
    final result = quote(distanceMeters: 2000, passengerCount: 3);
    expect(result.farePerPassengerCentavos, 1500);
    expect(result.unitFareCentavos, 1500);
    expect(result.partyTotalCentavos, 4500);
  });

  group('passenger limits', () {
    test('pooling accepts min and max', () {
      expect(quote(distanceMeters: 0, passengerCount: 1), isA<FareQuote>());
      expect(quote(distanceMeters: 0, passengerCount: 4), isA<FareQuote>());
    });

    test('pooling rejects zero, negative, and max plus one', () {
      for (final count in [0, -1, 5]) {
        expect(
          () => quote(distanceMeters: 0, passengerCount: count),
          throwsArgumentError,
        );
      }
    });

    // REVISED 31 August 2026 (Calamba City Hall). The Espesyal operating cap
    // moved from the ordinance's printed 3 to an LGU-approved 4 when pooling
    // was withdrawn as a bookable option.
    test('special accepts min and the raised max of four', () {
      expect(
        quote(distanceMeters: 0, rideType: RideType.special),
        isA<FareQuote>(),
      );
      expect(
        quote(distanceMeters: 0, rideType: RideType.special, passengerCount: 4),
        isA<FareQuote>(),
      );
    });

    test('the fourth Espesyal passenger costs nothing extra', () {
      // Espesyal is billed kada byahe, so raising the cap must not move a fare.
      expect(
        quote(
          distanceMeters: 3000,
          rideType: RideType.special,
          passengerCount: 4,
        ).partyTotalCentavos,
        quote(
          distanceMeters: 3000,
          rideType: RideType.special,
          passengerCount: 1,
        ).partyTotalCentavos,
      );
    });

    test('special rejects zero, negative, and max plus one', () {
      for (final count in [0, -1, 5]) {
        expect(
          () => quote(
            distanceMeters: 0,
            rideType: RideType.special,
            passengerCount: count,
          ),
          throwsArgumentError,
        );
      }
    });
  });

  // The same figures as supabase/tests/100_pickup_leg_fare_test.sql: the
  // phone's quote and the server's charge must not part.
  test('the pickup charge is the per-km rate by the metre, to the peso', () {
    final regular = quote(distanceMeters: 2400, rideType: RideType.special);
    expect(calculator.pickupChargeCentavos(regular, 0), 0);
    expect(calculator.pickupChargeCentavos(regular, 400), 300); // 3.20
    expect(calculator.pickupChargeCentavos(regular, 1300), 1000); // 10.40
    expect(calculator.pickupChargeCentavos(regular, 2500), 2000); // 20.00

    final discounted = quote(
      distanceMeters: 2400,
      rideType: RideType.special,
      discountClass: DiscountClass.discounted,
    );
    expect(calculator.pickupChargeCentavos(discounted, 1300), 800); // 8.32
  });

  test('rejects NaN, infinity, and negative distance', () {
    for (final distance in [double.nan, double.infinity, -0.001]) {
      expect(() => quote(distanceMeters: distance), throwsArgumentError);
    }
  });
  test('staged minimum fares separate driver receipts and system fees', () {
    for (var count = 1; count <= 4; count++) {
      for (final discounted in [false, true]) {
        final quote = calculator.quote(
          distanceMeters: 2000,
          rideType: RideType.special,
          passengerCount: count,
          discountClass: discounted
              ? DiscountClass.discounted
              : DiscountClass.full,
          appFareEnabled: true,
        );
        const full = 7500; // flat PHP10 supplement for 1-4 passengers
        expect(quote.partyTotalCentavos, discounted ? full * .8 : full);
        expect(quote.systemFeeCentavos, discounted ? 400 : 500);
        expect(
          quote.driverReceiptsCentavos,
          quote.partyTotalCentavos - quote.systemFeeCentavos,
        );
        expect(quote.unitFareCentavos, discounted ? 4800 : 6000);
      }
    }
  });

  test(
    'staged fares preserve literal distance discounts and do not stack pickup',
    () {
      final quote = calculator.quote(
        distanceMeters: 3000,
        rideType: RideType.special,
        passengerCount: 4,
        discountClass: DiscountClass.discounted,
        appFareEnabled: true,
      );
      expect(quote.partyTotalCentavos, 6600); // printed54 + supplement8 + fee4
      // Pickup allowance 16.00 beyond the 8.00 supplement: 8.00 more, never stacked.
      expect(calculator.maximumPickupExtraCentavos(quote, 2500), 800);
      final single = calculator.quote(
        distanceMeters: 2000,
        rideType: RideType.special,
        passengerCount: 1,
        discountClass: DiscountClass.full,
        appFareEnabled: true,
      );
      expect(calculator.maximumPickupExtraCentavos(single, 1300), 0);
      expect(calculator.maximumPickupExtraCentavos(single, 2500), 1000);
      expect(
        single.partyTotalCentavos +
            calculator.maximumPickupExtraCentavos(single, 2500),
        8500,
      );
      expect(single.fareMatrixVersion, 'app-fare-v1');
    },
  );
}
