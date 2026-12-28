import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/mobile_settings.dart';
import '../../config/app_config.dart';
import '../mock/demo_state.dart';
import '../remote/android_trip_tracking.dart';
import '../remote/geolocator_location_repository.dart';
import '../remote/location_iq_geocoding_repository.dart';
import '../remote/maptiler_geocoding_repository.dart';
import '../remote/openrouteservice_routing_repository.dart';
import '../remote/google_places_geocoding_repository.dart';
import '../remote/google_routes_routing_repository.dart';
import '../remote/chosen_routing_repository.dart';
import '../remote/supabase_chat_repository.dart';
import '../remote/ride_time_client.dart';
import '../remote/supabase_ride_repository.dart';
import '../mock/local_chat_repository.dart';
import '../mock/mock_fare_repository.dart';
import '../mock/mock_safety_repository.dart';
import '../remote/hive_notifications_repository.dart';
import '../repositories/account_rules_repository.dart';
import '../repositories/sign_in_attempts.dart';
import '../repositories/auth_repository.dart';
import '../repositories/email_confirmation_repository.dart';
import '../repositories/hybrid_auth_repository.dart';
import '../remote/supabase_auth_repository.dart';
import '../remote/supabase_email_confirmation_repository.dart';
import '../repositories/chat_repository.dart';
import '../repositories/geocoding_repository.dart';
import '../repositories/location_repository.dart';
import '../repositories/notifications_repository.dart';
import '../repositories/routing_repository.dart';
import '../repositories/fare_repository.dart';
import '../repositories/safety_repository.dart';
import '../repositories/saved_places_repository.dart';
import '../repositories/driver_documents_repository.dart';
import '../repositories/expiry_reader.dart';
import '../../domain/models/demo_user.dart';
import '../remote/supabase_driver_documents_repository.dart';

// DemoState is a mutable ChangeNotifier exposed through a plain Provider.
// Selecting currentUser on that Provider misses changes inside the same state.
// Retire account resources immediately, without restarting trip subscriptions
// for a GPS update, profile photo refresh or another unrelated notification.
DemoUser? _watchAccount(Ref ref) {
  final state = ref.watch(demoStateProvider);
  final account = state.currentUser;
  void checkAccount() {
    final current = state.currentUser;
    if (current?.email != account?.email || current?.role != account?.role) {
      ref.invalidateSelf();
    }
  }

  state.addListener(checkAccount);
  ref.onDispose(() => state.removeListener(checkAccount));
  return account;
}

SupabaseClient? _accountClient(DemoUser? user) {
  if (user == null || user.isDemoAccount) return null;
  final client = _supabaseClient();
  if (client?.auth.currentUser?.email?.toLowerCase() !=
      user.email.toLowerCase()) {
    return null;
  }
  return client;
}

final driverDocumentsRepositoryProvider =
    Provider.autoDispose<DriverDocumentsRepository?>((ref) {
      final client = _accountClient(_watchAccount(ref));
      if (client == null) return null;
      final transport = http.Client();
      ref.onDispose(transport.close);
      return SupabaseDriverDocumentsRepository(client, transport);
    });

/// Null in demo mode, which has no reports or blocks.
final accountRulesRepositoryProvider =
    Provider.autoDispose<AccountRulesRepository?>((ref) {
      final client = _accountClient(_watchAccount(ref));
      if (client == null) return null;
      return SupabaseAccountRulesRepository(client);
    });

final signInAttemptsProvider = Provider<SignInAttempts>(
  (ref) => SignInAttempts(
    Hive.isBoxOpen('arangcada_demo')
        ? Hive.box<String>('arangcada_demo')
        : null,
  ),
);

/// Share one request between the driver's dashboard and the records screen.
/// Only the records screen needs to offer recovery on a failed read.
final driverRecordsProvider = FutureProvider.autoDispose<DriverRecords?>((
  ref,
) async {
  final repository = ref.watch(driverDocumentsRepositoryProvider);
  final role = _watchAccount(ref)?.role;
  if (repository == null || role != DemoRole.driver) return null;
  return repository.load();
}, retry: (_, _) => null);

final savedPlacesRepositoryProvider =
    Provider.autoDispose<SavedPlacesRepository>((ref) {
      final user = _watchAccount(ref);
      final accountId = user == null
          ? null
          : user.isDemoAccount
          ? 'demo:${user.email}'
          : _accountClient(user)?.auth.currentUser?.id;
      return SavedPlacesRepository(
        Hive.isBoxOpen('arangcada_demo')
            ? Hive.box<String>('arangcada_demo')
            : null,
        accountId,
      );
    });

/// Resolves saved Google IDs without keeping provider content on disk. Screens
/// that list saved places call this once when they open; true means rebuild.
Future<bool> refreshStaleSavedPlaces(WidgetRef ref) async {
  try {
    return await ref
        .read(savedPlacesRepositoryProvider)
        .refreshStale(ref.read(geocodingRepositoryProvider));
  } catch (_) {
    return false;
  }
}

SupabaseClient? _supabaseClient() {
  if (!AppConfig.isSupabaseConfigured) return null;
  try {
    return Supabase.instance.client;
  } catch (_) {
    return null;
  }
}

final demoStateProvider = Provider<DemoState>((ref) {
  // Never construct a commuter shell from stale JWT metadata while a restored
  // driver session is waiting for its authoritative profiles row.
  final state = DemoState();
  ref.onDispose(state.dispose);
  return state;
});

/// Routing waits for the authoritative profile before choosing a role's shell.
/// A network failure stays recoverable on the splash; it is not a sign-out.
final sessionRestorationProvider = FutureProvider<void>((ref) async {
  final state = ref.read(demoStateProvider);
  final client = _supabaseClient();
  final user = client?.auth.currentUser;
  if (client == null || user == null || state.currentUser != null) return;
  await SupabaseAuthRepository(client, state).restoreProfile(user);
}, retry: (_, _) => null);

/// The human check shown before a sign-in, sign-up or reset request. It
/// answers with nothing here; the app supplies the real one at start-up,
/// because it needs a screen to appear on.
final authCaptchaProvider = Provider<Future<String?> Function()>(
  (ref) =>
      () async => null,
);

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final state = ref.watch(demoStateProvider);
  final client = _supabaseClient();
  return HybridAuthRepository(
    state: state,
    live: client == null
        ? null
        : SupabaseAuthRepository(
            client,
            state,
            captcha: ref.watch(authCaptchaProvider),
          ),
  );
});

/// Null without a Supabase project (demo mode): there is nothing to confirm.
final emailConfirmationRepositoryProvider =
    Provider<EmailConfirmationRepository?>((ref) {
      final client = _supabaseClient();
      return client == null
          ? null
          : SupabaseEmailConfirmationRepository(
              client,
              ref.watch(demoStateProvider),
            );
    });

final fareRepositoryProvider = Provider<FareRepository>((ref) {
  return const MockFareRepository();
});

final safetyRepositoryProvider = Provider<SafetyRepository>((ref) {
  return MockSafetyRepository(ref.watch(demoStateProvider));
});

/// Real for every account, demo or not -- unlike ride/chat/safety, a
/// notification history has no per-account server state to fake; it is
/// just whatever this device has actually received, which is equally real
/// (or equally empty) either way.
final notificationsRepositoryProvider = Provider<NotificationsRepository>((
  ref,
) {
  return const HiveNotificationsRepository();
});

final liveRideRepositoryProvider = Provider<SupabaseRideRepository?>((ref) {
  final client = _accountClient(_watchAccount(ref));
  if (client == null) return null;
  final state = ref.read(demoStateProvider);
  final repository = SupabaseRideRepository(
    client,
    state,
    ref.read(locationRepositoryProvider),
    ref.read(fareRepositoryProvider),
    geocoding: ref.read(geocodingRepositoryProvider),
    rideNow: ref.read(rideNowProvider),
    tracking:
        !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android &&
            state.currentUser?.role == DemoRole.driver
        ? AndroidTripTracking()
        : null,
  );
  ref.onDispose(repository.dispose);
  return repository;
});

final localChatRepositoryProvider = Provider<LocalChatRepository>((ref) {
  final sampleEnabled = ref.watch(
    demoStateProvider.select((s) => s.sampleContentEnabled),
  );
  final repository = LocalChatRepository(sampleContent: sampleEnabled);
  ref.onDispose(repository.dispose);
  return repository;
});

/// Real authenticated accounts share trip-scoped Realtime chat. Hidden local
/// demo accounts keep their existing isolated on-device walkthrough.
final chatRepositoryProvider = Provider<ChatRepository>((ref) {
  final rides = ref.watch(liveRideRepositoryProvider);
  if (rides == null) {
    return ref.watch(localChatRepositoryProvider);
  }
  final repository = SupabaseChatRepository(_supabaseClient()!, rides);
  ref.onDispose(repository.dispose);
  return repository;
});

/// Unread badge source for the Chat tab.
final chatUnreadCountProvider = Provider<int>((ref) {
  final repository = ref.watch(chatRepositoryProvider);
  return repository.totalUnread;
});

// ---------------------------------------------------------------------------
// Live integrations.
//
// These provider-neutral map/location services work for both connected and
// explicit local-demo accounts.
// ---------------------------------------------------------------------------

/// Road geometry for display only. Its distance and duration must never reach
/// the fare calculator -- billing uses Haversine (see `domain/fare/`).
///
/// Google Routes is preferred when configured (better unnamed/barangay-road
/// coverage than ORS in Calamba) while the Google map is on, and
/// openrouteservice otherwise -- never one as a fallback for the other, since
/// Google's terms keep each provider's route on its own map (see
/// ChosenRoutingRepository). A Google map with no Routes key shows no road
/// line; it must not silently draw an ORS route on the Google map.
final routingRepositoryProvider = Provider<RoutingRepository>((ref) {
  final ors = OpenRouteServiceRoutingRepository();
  ref.onDispose(ors.dispose);
  final google = GoogleRoutesRoutingRepository();
  ref.onDispose(google.dispose);
  return ChosenRoutingRepository(
    google: google,
    ors: ors,
    useGoogle: () => useGoogleStack,
  );
});

/// Place search and pin labels. Google Places when configured (with the
/// Google map), else MapTiler, which also backs Google when its quota runs
/// out and always answers pin labels. A build made for LocationIQ searches
/// with it instead of both (AppConfig.isLocationIqConfigured).
final geocodingRepositoryProvider = Provider<GeocodingRepository>((ref) {
  final mapTiler = MapTilerGeocodingRepository();
  ref.onDispose(mapTiler.dispose);
  // No Google place search in such a build, so no Google coordinate is ever
  // tested against the service area.
  if (AppConfig.isLocationIqConfigured) {
    final locationIq = LocationIqGeocodingRepository(
      pins: mapTiler,
      accessToken: () =>
          Supabase.instance.client.auth.currentSession?.accessToken,
    );
    ref.onDispose(locationIq.dispose);
    return locationIq;
  }
  if (!AppConfig.isGooglePlacesConfigured) return mapTiler;

  final google = GooglePlacesGeocodingRepository(
    fallback: mapTiler,
    enabled: () => useGoogleStack && serviceChoices.value.search == 'google',
  );
  ref.onDispose(google.dispose);
  return google;
});

/// Device GPS. While-in-use only.
final locationRepositoryProvider = Provider<LocationRepository>((ref) {
  return const GeolocatorLocationRepository();
});

/// Null means the rating is unavailable. A result with a null average means
/// the account has too few ratings to show an average yet.
final averageRatingProvider = FutureProvider.autoDispose
    .family<AverageRating?, String?>((ref, tripId) async {
      try {
        return await ref
            .watch(accountRulesRepositoryProvider)
            ?.averageRating(tripId);
      } catch (_) {
        return null;
      }
    });

/// Reads the expiry date off a document photo, on the phone. A test puts its
/// own in place of the camera text reader.
final expiryReaderProvider = Provider<Future<DateTime?> Function(Uint8List)>(
  (_) => readExpiryDate,
);
