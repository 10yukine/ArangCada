import 'package:arangcada/app/theme/app_colors.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/core/geo/haversine.dart';
import 'package:arangcada/core/widgets/arang_ui.dart';
import 'package:arangcada/core/widgets/labeled_text_field.dart';
import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:arangcada/data/repositories/notifications_repository.dart';
import 'package:arangcada/demo/demo_data.dart';
import 'package:arangcada/domain/fare/fare_calculator.dart';
import 'package:arangcada/domain/fare/fare_matrix.dart';
import 'package:arangcada/domain/models/app_notification.dart';
import 'package:arangcada/domain/models/booking.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:arangcada/domain/state/driver_trip_state_machine.dart';
import 'package:arangcada/features/auth/complete_mobile_profile_screen.dart';
import 'package:arangcada/features/auth/forgot_password_screen.dart';
import 'package:arangcada/features/auth/reset_password_screen.dart';
import 'package:arangcada/features/auth/update_required_screen.dart';
import 'package:arangcada/features/booking/searching_for_driver_screen.dart';
import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:arangcada/features/home/commuter_home_screen.dart';
import 'package:arangcada/features/profile/edit_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Location extends LocationRepository {
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<LocationFix> currentLocation() async => LocationFix(
    coordinate: const GeoCoordinate(latitude: 14.2085, longitude: 121.1555),
    accuracyMeters: 18,
    timestamp: DateTime.utc(2026, 9, 28),
  );
}

class _NoNotes implements NotificationsRepository {
  @override
  List<AppNotificationRecord> history() => const [];
  @override
  Future<void> markRead(String id) async {}
}

DemoState _state(DemoRole role) {
  final state = DemoState(
    initialUser: DemoUser(
      email: 'large-text@example.com',
      displayName: 'Sample Account',
      role: role,
      mobileNumber: '+639171234567',
      phoneVerified: role == DemoRole.driver,
    ),
  );
  state.setPickup(DemoData.calambaCrossing);
  state.setDestination(DemoData.places[3]);
  return state;
}

DemoBooking _searching() {
  return DemoBooking.draft(
    pickupName: 'Current location',
    destinationName: 'SM City Calamba',
    rideType: RideType.special,
    passengerCount: 1,
    userFareClass: UserFareClass.regular,
    paymentMethod: PaymentMethod.cash,
    fareQuote: const FareCalculator().quote(
      distanceMeters: 2400,
      rideType: RideType.special,
      passengerCount: 1,
      discountClass: DiscountClass.full,
    ),
  )..status = BookingStatus.searching;
}

Future<void> _pump(
  WidgetTester tester,
  DemoState state,
  Widget screen, {
  required double width,
  required bool dark,
}) async {
  tester.view.physicalSize = Size(width, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(state.dispose);
  AppColors.dark = dark;
  addTearDown(() => AppColors.dark = false);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        demoStateProvider.overrideWithValue(state),
        driverScreenAwakeProvider.overrideWithValue((_) async {}),
        averageRatingProvider.overrideWith(
          (ref, id) => (average: 4.75, total: 12),
        ),
        locationRepositoryProvider.overrideWithValue(_Location()),
        notificationsRepositoryProvider.overrideWithValue(_NoNotes()),
      ],
      child: MaterialApp(
        theme: AppTheme.current,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: screen,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 600));
}

/// Assert visible pixels are not cut, rather than just looking for the
/// underlying Text widget. An ellipsis is legal layout, not a Flutter error.
Future<void> _expectReadable(WidgetTester tester, String label) async {
  final finder = find.text(label);
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pump();
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  expect(paragraph.didExceedMaxLines, isFalse, reason: label);
  expect(finder.hitTestable(), findsOneWidget, reason: label);
}

void main() {
  setUpAll(() async {
    // Use the app's actual font, rather than Flutter's synthetic Ahem.
    final loader = FontLoader('Fredoka')
      ..addFont(rootBundle.load('assets/fonts/Fredoka-Variable.ttf'));
    await loader.load();
  });

  testWidgets('wrapped action still taps and inline action stays compact', (
    tester,
  ) async {
    var presses = 0;
    await _pump(
      tester,
      _state(DemoRole.commuter),
      Scaffold(
        body: Center(
          child: SizedBox(
            width: 220,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ArangButton(
                  label: 'Send verification code',
                  icon: Icons.arrow_forward,
                  iconTrailing: true,
                  onPressed: () => presses++,
                ),
                const ArangButton(label: 'Not available', onPressed: null),
                ArangButton(
                  label: 'Send link',
                  expand: false,
                  onPressed: () => presses++,
                ),
              ],
            ),
          ),
        ),
      ),
      width: 320,
      dark: false,
    );
    await _expectReadable(tester, 'Send verification code');
    await tester.tap(find.text('Send verification code'));
    await tester.pump();
    expect(presses, 1);
    await tester.tap(find.text('Not available'));
    expect(presses, 1);
    final inline = find.ancestor(
      of: find.text('Send link'),
      matching: find.byType(ArangButton),
    );
    expect(tester.getSize(inline).width, lessThan(220));
    await tester.tap(inline);
    await tester.pump();
    expect(presses, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('large text keeps phone and email fields named and readable', (
    tester,
  ) async {
    final phone = TextEditingController();
    final email = TextEditingController();
    addTearDown(phone.dispose);
    addTearDown(email.dispose);
    await _pump(
      tester,
      _state(DemoRole.commuter),
      Scaffold(
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          children: [
            LabeledTextField(
              label: 'Mobile number',
              controller: phone,
              icon: Icons.phone_outlined,
              hintText: '09XX XXX XXXX',
              keyboardType: TextInputType.phone,
            ),
            LabeledTextField(
              label: 'Email address',
              controller: email,
              icon: Icons.email_outlined,
              hintText: 'you@example.com',
              keyboardType: TextInputType.emailAddress,
            ),
          ],
        ),
      ),
      width: 320,
      dark: true,
    );
    for (final label in ['Mobile number', 'Email address']) {
      await _expectReadable(tester, label);
      final field = find.byType(TextField).at(label == 'Mobile number' ? 0 : 1);
      final data = tester.getSemantics(field).getSemanticsData();
      expect(data.label, contains(label));
      expect(data.flagsCollection.isTextField, isTrue);
    }
    await _expectReadable(tester, '09XX XXX XXXX');
    await _expectReadable(tester, 'you@example.com');
    await tester.pumpWidget(const SizedBox());
  });

  const actions = <String, Widget>{
    'Send verification code': CompleteMobileProfileScreen(),
    'Save new password': ResetPasswordScreen(),
    'Send Reset Link': ForgotPasswordScreen(),
    'Get the update': UpdateRequiredScreen(),
    'Cancel ride request': SearchingForDriverScreen(),
    'Save contact info': EditProfileScreen(),
  };
  for (final width in [320.0, 360.0]) {
    for (final dark in [false, true]) {
      for (final action in actions.entries) {
        testWidgets('${action.key} readable at ${width.toInt()} dp, 200%, '
            '${dark ? "dark" : "light"}', (tester) async {
          final state = _state(DemoRole.commuter);
          if (action.value is SearchingForDriverScreen) {
            state.setActiveBooking(_searching());
          }
          await _pump(tester, state, action.value, width: width, dark: dark);
          await _expectReadable(tester, action.key);
          expect(
            find.ancestor(
              of: find.text(action.key),
              matching: find.byType(ArangButton),
            ),
            findsOneWidget,
          );
          await tester.pumpWidget(const SizedBox());
        });
      }
      testWidgets('form labels readable at ${width.toInt()} dp, 200%, '
          '${dark ? "dark" : "light"}', (tester) async {
        final state = _state(DemoRole.commuter);
        await _pump(
          tester,
          state,
          const ResetPasswordScreen(),
          width: width,
          dark: dark,
        );
        await _expectReadable(tester, 'Repeat new password');
        final field = find.byType(TextField).at(1);
        await tester.ensureVisible(field);
        await tester.pump();
        final data = tester.getSemantics(field).getSemanticsData();
        expect(data.label, contains('Repeat new password'));
        expect(data.flagsCollection.isTextField, isTrue);
        await tester.tap(field);
        await tester.pump(const Duration(milliseconds: 250));
        await _expectReadable(tester, 'Re-enter your new password');
        await tester.enterText(field, 'samplePass123');
        await tester.pump();
        expect(
          tester.widget<TextField>(field).controller!.text,
          'samplePass123',
        );
        await _expectReadable(tester, 'Repeat new password');
        await tester.pumpWidget(const SizedBox());
      });
      testWidgets('passenger identity readable at ${width.toInt()} dp, 200%, '
          '${dark ? "dark" : "light"}', (tester) async {
        final state = _state(DemoRole.driver)
          ..liveCommuterName = 'Maria Clara Santos-Dela Cruz'
          ..liveTripId = 'sample-trip';
        state.driverTrip.status = DriverTripStatus.incoming;
        await _pump(
          tester,
          state,
          const DriverHomeScreen(),
          width: width,
          dark: dark,
        );
        await _expectReadable(tester, state.liveCommuterName!);
        await tester.pumpWidget(const SizedBox());
      });
      testWidgets('pickup and destination readable at ${width.toInt()} dp, '
          '200%, ${dark ? "dark" : "light"}', (tester) async {
        final state = _state(DemoRole.commuter);
        state.setDestination(
          const DemoPlace(
            id: 'sample-destination',
            name: 'SM City Calamba, National Highway',
            address: '',
            coordinate: GeoCoordinate(latitude: 14.2031, longitude: 121.1550),
          ),
        );
        await _pump(
          tester,
          state,
          const CommuterHomeScreen(),
          width: width,
          dark: dark,
        );
        await _expectReadable(tester, state.pickup.name);
        await _expectReadable(tester, state.destination!.name);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
