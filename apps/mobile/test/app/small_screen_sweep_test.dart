import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/core/geo/haversine.dart';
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
import 'package:arangcada/features/auth/age_check_screen.dart';
import 'package:arangcada/features/auth/complete_mobile_profile_screen.dart';
import 'package:arangcada/features/auth/forgot_password_screen.dart';
import 'package:arangcada/features/auth/login_screen.dart';
import 'package:arangcada/features/auth/reset_password_screen.dart';
import 'package:arangcada/features/auth/sign_up_screen.dart';
import 'package:arangcada/features/auth/terms_screen.dart';
import 'package:arangcada/features/auth/update_required_screen.dart';
import 'package:arangcada/features/auth/verify_phone_screen.dart';
import 'package:arangcada/features/booking/booking_review_screen.dart';
import 'package:arangcada/features/booking/driver_matched_screen.dart';
import 'package:arangcada/features/booking/ride_options_screen.dart';
import 'package:arangcada/features/booking/searching_for_driver_screen.dart';
import 'package:arangcada/features/chat/chat_list_screen.dart';
import 'package:arangcada/features/chat/chat_thread_screen.dart';
import 'package:arangcada/features/driver/driver_earnings_screen.dart';
import 'package:arangcada/features/driver/driver_screens.dart';
import 'package:arangcada/features/fare/fare_matrix_screen.dart';
import 'package:arangcada/features/home/commuter_home_screen.dart';
import 'package:arangcada/features/notifications/notifications_screen.dart';
import 'package:arangcada/features/profile/about_screen.dart';
import 'package:arangcada/features/profile/change_password_screen.dart';
import 'package:arangcada/features/profile/delete_account_screen.dart';
import 'package:arangcada/features/profile/developer_panel_screen.dart';
import 'package:arangcada/features/profile/discount_eligibility_screen.dart';
import 'package:arangcada/features/profile/driver_documents_screen.dart';
import 'package:arangcada/features/profile/edit_profile_screen.dart';
import 'package:arangcada/features/profile/profile_detail_screens.dart';
import 'package:arangcada/features/profile/profile_screen.dart';
import 'package:arangcada/features/profile/reports_and_blocks_screen.dart';
import 'package:arangcada/features/profile/support_screen.dart';
import 'package:arangcada/features/rating/driver_rating_screen.dart';
import 'package:arangcada/features/rating/rating_screen.dart';
import 'package:arangcada/features/receipt/digital_receipt_screen.dart';
import 'package:arangcada/features/search/destination_search_screen.dart';
import 'package:arangcada/features/search/pin_on_map_screen.dart';
import 'package:arangcada/features/splash/splash_screen.dart';
import 'package:arangcada/features/trip/active_trip_screen.dart';
import 'package:arangcada/features/trips/trips_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

DemoBooking _booking({bool completed = false}) {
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
  if (completed) booking.status = BookingStatus.completed;
  return booking;
}

DemoState _state(DemoRole role, {DemoBooking? booking}) {
  final state = DemoState(
    initialUser: DemoUser(
      email: 'sweep@example.com',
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

/// Every screen at the smallest supported phone (320 x 640) with the
/// existing 1.3x text setting and the 2.0x system-font target. A RenderFlex overflow or any other build error
/// fails the screen by name.
void main() {
  final screens = <String, (DemoRole, DemoBooking?, Widget)>{
    'complete mobile profile': (
      DemoRole.commuter,
      null,
      const CompleteMobileProfileScreen(),
    ),
    'forgot password': (DemoRole.commuter, null, const ForgotPasswordScreen()),
    'reset password': (DemoRole.commuter, null, const ResetPasswordScreen()),
    'update required': (DemoRole.commuter, null, const UpdateRequiredScreen()),
    'driver matched': (
      DemoRole.commuter,
      (_booking()..status = BookingStatus.matched),
      const DriverMatchedScreen(),
    ),
    'searching for driver': (
      DemoRole.commuter,
      (_booking()..status = BookingStatus.searching),
      const SearchingForDriverScreen(),
    ),
    'chat list': (DemoRole.commuter, null, const ChatListScreen()),
    'chat thread': (
      DemoRole.commuter,
      null,
      const ChatThreadScreen(threadId: 'thread-active'),
    ),
    'notifications': (DemoRole.commuter, null, const NotificationsScreen()),
    'about arang cada': (DemoRole.commuter, null, const AboutArangCadaScreen()),
    'change password': (DemoRole.commuter, null, const ChangePasswordScreen()),
    'developer panel': (DemoRole.commuter, null, const DeveloperPanelScreen()),
    'discount eligibility': (
      DemoRole.commuter,
      null,
      const DiscountEligibilityScreen(),
    ),
    'driver documents': (DemoRole.driver, null, const DriverDocumentsScreen()),
    'edit profile': (DemoRole.commuter, null, const EditProfileScreen()),
    'saved places': (DemoRole.commuter, null, const SavedPlacesScreen()),
    'app settings': (DemoRole.commuter, null, const AppSettingsScreen()),
    'reports and blocks': (
      DemoRole.commuter,
      null,
      const ReportsAndBlocksScreen(),
    ),
    'support': (DemoRole.commuter, null, const SupportScreen()),
    'driver rating': (DemoRole.driver, null, const DriverRatingScreen()),
    'pin on map': (DemoRole.commuter, null, const PinOnMapScreen()),
    'splash': (DemoRole.commuter, null, const SplashScreen()),
    'active trip': (
      DemoRole.commuter,
      (_booking()..status = BookingStatus.inProgress),
      const ActiveTripScreen(),
    ),
    for (final status in [
      DriverTripStatus.incoming,
      DriverTripStatus.accepted,
      DriverTripStatus.arrivedAtPickup,
      DriverTripStatus.inProgress,
      DriverTripStatus.completed,
    ])
      'driver home ${status.name}': (
        DemoRole.driver,
        null,
        const DriverHomeScreen(),
      ),
    'driver profile': (DemoRole.driver, null, const ProfileScreen()),
    'driver chat': (DemoRole.driver, null, const ChatListScreen()),
    'driver trips': (DemoRole.driver, null, const TripsScreen()),
    'login': (DemoRole.commuter, null, const LoginScreen()),
    'age check': (DemoRole.commuter, null, const AgeCheckScreen()),
    'terms': (DemoRole.commuter, null, const TermsScreen()),
    'sign up': (DemoRole.commuter, null, const SignUpScreen()),
    'verify phone': (DemoRole.commuter, null, const VerifyPhoneScreen()),
    'commuter home': (DemoRole.commuter, null, const CommuterHomeScreen()),
    'destination search': (
      DemoRole.commuter,
      null,
      const DestinationSearchScreen(),
    ),
    'ride options': (DemoRole.commuter, null, const RideOptionsScreen()),
    'booking review': (
      DemoRole.commuter,
      _booking(),
      const BookingReviewScreen(),
    ),
    'rating': (
      DemoRole.commuter,
      _booking(completed: true),
      const RatingScreen(),
    ),
    'receipt': (
      DemoRole.commuter,
      _booking(completed: true),
      const DigitalReceiptScreen(),
    ),
    'trips': (DemoRole.commuter, null, const TripsScreen()),
    'profile': (DemoRole.commuter, null, const ProfileScreen()),
    'fare matrix': (DemoRole.commuter, null, const FareMatrixScreen()),
    'driver home': (DemoRole.driver, null, const DriverHomeScreen()),
    'driver earnings': (DemoRole.driver, null, const DriverEarningsScreen()),
    'delete account': (DemoRole.commuter, null, const DeleteAccountScreen()),
  };

  for (final scale in [1.3, 2.0]) {
    for (final MapEntry(key: name, value: (role, booking, screen))
        in screens.entries) {
      testWidgets('$name fits 320x640 at ${scale}x text', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        if (screen is AppSettingsScreen) {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('dexterous.com/flutter/local_notifications'),
            (call) async => true,
          );
        }
        final state = _state(role, booking: booking);
        if (name.startsWith('driver home ')) {
          state.driverTrip.status = DriverTripStatus.values.byName(
            name.split(' ').last,
          );
          state.liveTripId = 'sample-trip';
        }
        if (screen is ChatThreadScreen) state.setSampleContent(true);
        if (screen is DriverRatingScreen) {
          state.driverTrip.status = DriverTripStatus.completed;
        }
        if (screen is DriverMatchedScreen || screen is ActiveTripScreen) {
          state.liveTripId = 'sample-trip';
        }
        addTearDown(state.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              demoStateProvider.overrideWithValue(state),
              driverScreenAwakeProvider.overrideWithValue((_) async {}),
              averageRatingProvider.overrideWith(
                (ref, id) => (average: 4.75, total: 12),
              ),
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
              home: screen,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        if (screen is ChatListScreen && role == DemoRole.driver) {
          expect(find.textContaining('chats with passengers'), findsOneWidget);
        }
        if (screen is ActiveTripScreen || screen is DriverMatchedScreen) {
          expect(find.text('4.8'), findsOneWidget, reason: name);
        }
        if (name == 'driver home' ||
            screen is CommuterHomeScreen ||
            screen is ProfileScreen) {
          expect(find.text('4.8'), findsOneWidget, reason: name);
        }
        if (name == 'driver home inProgress') {
          // Three labelled trip buttons in one row cut to "C..." here, so
          // Maps moves to a row of its own on a small phone at large text.
          final chat = tester.getRect(find.text('Chat'));
          final maps = tester.getRect(find.text('Maps'));
          expect(maps.top, greaterThan(chat.bottom));
        }
        if (screen is ChatListScreen) {
          expect(find.text('All').hitTestable(), findsOneWidget);
          expect(find.text('Unread').hitTestable(), findsOneWidget);
        }
        if (screen is NotificationsScreen || screen is TripsScreen) {
          final action = find.text(
            screen is NotificationsScreen
                ? 'Back to Home'
                : role == DemoRole.driver
                ? 'Go Online'
                : 'Book a Ride',
          );
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          expect(action.hitTestable(), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
