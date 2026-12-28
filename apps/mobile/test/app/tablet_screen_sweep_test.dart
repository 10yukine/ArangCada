import 'package:arangcada/app/shells/commuter_shell.dart';
import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/core/geo/haversine.dart';
import 'package:arangcada/core/widgets/adaptive_screen_frame.dart';
import 'package:arangcada/core/widgets/app_tab_bar.dart';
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
import 'package:arangcada/features/auth/age_check_screen.dart';
import 'package:arangcada/features/auth/login_screen.dart';
import 'package:arangcada/features/auth/sign_up_screen.dart';
import 'package:arangcada/features/auth/terms_screen.dart';
import 'package:arangcada/features/auth/verify_phone_screen.dart';
import 'package:arangcada/features/booking/booking_review_screen.dart';
import 'package:arangcada/features/booking/driver_matched_screen.dart';
import 'package:arangcada/features/booking/ride_options_screen.dart';
import 'package:arangcada/features/booking/searching_for_driver_screen.dart';
import 'package:arangcada/features/driver/driver_earnings_screen.dart';
import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:arangcada/features/fare/fare_matrix_screen.dart';
import 'package:arangcada/features/home/commuter_home_screen.dart';
import 'package:arangcada/features/notifications/notifications_screen.dart';
import 'package:arangcada/features/profile/profile_detail_screens.dart';
import 'package:arangcada/features/profile/delete_account_screen.dart';
import 'package:arangcada/features/profile/discount_eligibility_screen.dart';
import 'package:arangcada/features/profile/driver_documents_screen.dart';
import 'package:arangcada/features/profile/edit_profile_screen.dart';
import 'package:arangcada/features/profile/profile_screen.dart';
import 'package:arangcada/features/profile/support_screen.dart';
import 'package:arangcada/features/rating/rating_screen.dart';
import 'package:arangcada/features/receipt/digital_receipt_screen.dart';
import 'package:arangcada/features/search/destination_search_screen.dart';
import 'package:arangcada/features/trip/active_trip_screen.dart';
import 'package:arangcada/features/trips/trips_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Loc extends LocationRepository {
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

DemoBooking _booking({BookingStatus status = BookingStatus.searching}) {
  final booking = DemoBooking.draft(
    pickupName: 'Current location',
    destinationName: 'SM City Calamba, National Highway',
    rideType: RideType.special,
    passengerCount: 4,
    userFareClass: UserFareClass.regular,
    paymentMethod: PaymentMethod.cash,
    fareQuote: const FareCalculator().quote(
      distanceMeters: 2400,
      rideType: RideType.special,
      passengerCount: 4,
      discountClass: DiscountClass.full,
    ),
  );
  booking.status = status;
  return booking;
}

DemoState _state(DemoRole role, {DemoBooking? booking}) {
  final state = DemoState(
    initialUser: DemoUser(
      email: 'tablet-qa@example.com',
      displayName: 'Maria Clara Santos-Dela Cruz',
      role: role,
      mobileNumber: '+639171234567',
      phoneVerified: role == DemoRole.driver,
    ),
  );
  state.setPickup(
    const DemoPlace(
      id: 'gps',
      name: 'Current location',
      address: '',
      coordinate: GeoCoordinate(latitude: 14.2085, longitude: 121.1555),
    ),
  );
  state.setDestination(DemoData.places[3]);
  if (booking != null) state.setActiveBooking(booking);
  return state;
}

void main() {
  final tabletViewports = <String, Size>{
    'tablet portrait (800x1280)': const Size(800, 1280),
    'tablet landscape (1280x800)': const Size(1280, 800),
    'small tablet landscape (960x600)': const Size(960, 600),
  };

  final screens = <String, (DemoRole, DemoBooking?, Widget, bool)>{
    'login': (DemoRole.commuter, null, const LoginScreen(), false),
    'age check': (DemoRole.commuter, null, const AgeCheckScreen(), false),
    'terms': (DemoRole.commuter, null, const TermsScreen(), false),
    'sign up': (DemoRole.commuter, null, const SignUpScreen(), false),
    'verify phone': (DemoRole.commuter, null, const VerifyPhoneScreen(), false),
    'commuter home': (
      DemoRole.commuter,
      null,
      const CommuterHomeScreen(),
      true,
    ),
    'destination search': (
      DemoRole.commuter,
      null,
      const DestinationSearchScreen(),
      false,
    ),
    'ride options': (DemoRole.commuter, null, const RideOptionsScreen(), false),
    'booking review': (
      DemoRole.commuter,
      _booking(),
      const BookingReviewScreen(),
      false,
    ),
    'searching for driver': (
      DemoRole.commuter,
      _booking(status: BookingStatus.searching),
      const SearchingForDriverScreen(),
      false,
    ),
    'driver matched': (
      DemoRole.commuter,
      _booking(status: BookingStatus.matched),
      const DriverMatchedScreen(),
      false,
    ),
    'active trip': (
      DemoRole.commuter,
      _booking(status: BookingStatus.inProgress),
      const ActiveTripScreen(),
      false,
    ),
    'rating': (
      DemoRole.commuter,
      _booking(status: BookingStatus.completed),
      const RatingScreen(),
      false,
    ),
    'receipt': (
      DemoRole.commuter,
      _booking(status: BookingStatus.completed),
      const DigitalReceiptScreen(),
      false,
    ),
    'trips': (DemoRole.commuter, null, const TripsScreen(), true),
    'profile': (DemoRole.commuter, null, const ProfileScreen(), true),
    'edit profile': (DemoRole.commuter, null, const EditProfileScreen(), false),
    'saved places': (DemoRole.commuter, null, const SavedPlacesScreen(), false),
    'notifications': (
      DemoRole.commuter,
      null,
      const NotificationsScreen(),
      false,
    ),
    'app settings': (DemoRole.commuter, null, const AppSettingsScreen(), false),
    'discount eligibility': (
      DemoRole.commuter,
      null,
      const DiscountEligibilityScreen(),
      false,
    ),
    'support': (DemoRole.commuter, null, const SupportScreen(), false),
    'fare matrix': (DemoRole.commuter, null, const FareMatrixScreen(), false),
    'driver home': (DemoRole.driver, null, const DriverHomeScreen(), true),
    'driver earnings': (
      DemoRole.driver,
      null,
      const DriverEarningsScreen(),
      false,
    ),
    'driver documents': (
      DemoRole.driver,
      null,
      const DriverDocumentsScreen(),
      false,
    ),
    'delete account': (
      DemoRole.commuter,
      null,
      const DeleteAccountScreen(),
      false,
    ),
  };

  const tabDestinations = [
    AppTabDestination(
      icon: Icons.home_outlined,
      selectedIcon: Icons.home,
      label: 'Home',
    ),
    AppTabDestination(
      icon: Icons.chat_bubble_outline,
      selectedIcon: Icons.chat_bubble,
      label: 'Chat',
    ),
    AppTabDestination(
      icon: Icons.access_time,
      selectedIcon: Icons.access_time_filled,
      label: 'Trips',
    ),
    AppTabDestination(
      icon: Icons.person_outline,
      selectedIcon: Icons.person,
      label: 'Profile',
    ),
  ];

  for (final scale in [1.3, 2.0]) {
    for (final MapEntry(key: viewportName, value: size)
        in tabletViewports.entries) {
      for (final MapEntry(key: name, value: (role, booking, screen, inShell))
          in screens.entries) {
        testWidgets('$name fits $viewportName at ${scale}x text', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final state = _state(role, booking: booking);
          addTearDown(state.dispose);

          final framed = AdaptiveScreenFrame(child: screen);
          final root = inShell
              ? AdaptiveTabShell(
                  selectedIndex: 0,
                  onSelected: (_) {},
                  destinations: tabDestinations,
                  body: framed,
                )
              : framed;

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                demoStateProvider.overrideWithValue(state),
                locationRepositoryProvider.overrideWithValue(_Loc()),
                notificationsRepositoryProvider.overrideWithValue(_NoNotes()),
              ],
              child: MaterialApp(
                theme: AppTheme.current,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: root,
              ),
            ),
          );
          await tester.pump(
            name == 'app settings'
                ? const Duration(seconds: 11)
                : const Duration(milliseconds: 600),
          );
          expect(
            tester.takeException(),
            isNull,
            reason: '$name on $viewportName',
          );
          if (inShell) {
            expect(
              find.byType(NavigationRail),
              findsOneWidget,
              reason: '$name on $viewportName should show NavigationRail',
            );
          }
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
