import 'package:arangcada/data/remote/geolocator_location_repository.dart';
import 'package:arangcada/data/repositories/location_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

/// Permission is withdrawn after an optimistic preflight but before the fix.
class _PermissionRace extends GeolocatorPlatform {
  bool revoked = false;
  bool revokeBeforeFix = true;
  Exception? fixFailure;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    throw fixFailure ?? StateError('Unexpected GPS read');
  }

  int requests = 0;

  @override
  Future<bool> isLocationServiceEnabled() async {
    revoked = revokeBeforeFix;
    return true;
  }

  @override
  Future<LocationPermission> checkPermission() async =>
      revoked ? LocationPermission.denied : LocationPermission.whileInUse;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return LocationPermission.denied;
  }
}

void main() {
  const LocationRepository source = GeolocatorLocationRepository();
  late GeolocatorPlatform original;
  late _PermissionRace platform;
  setUp(() {
    original = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = platform = _PermissionRace();
  });
  tearDown(() => GeolocatorPlatform.instance = original);

  test(
    'automatic GPS cannot open a permission dialog after revocation',
    () async {
      await expectLater(source.automaticFix(), throwsA(isA<LocationFailure>()));
      expect(platform.requests, 0);
    },
  );

  for (final (pluginFailure, reason) in [
    (
      const PermissionDeniedException(null),
      LocationFailureReason.permissionDenied,
    ),
    (
      const LocationServiceDisabledException(),
      LocationFailureReason.serviceDisabled,
    ),
  ]) {
    test(
      'a lost ${reason.name} during an ongoing fix stops trip access',
      () async {
        platform.revokeBeforeFix = false;
        platform.fixFailure = pluginFailure;
        await expectLater(
          source.automaticFix(),
          throwsA(
            isA<LocationFailure>().having(
              (failure) => failure.reason,
              'reason',
              reason,
            ),
          ),
        );
        expect(platform.requests, 0);
      },
    );
  }

  test(
    'an explicit Try again still has its normal permission prompt',
    () async {
      await expectLater(
        source.currentLocation(),
        throwsA(isA<LocationFailure>()),
      );
      expect(platform.requests, 1);
    },
  );
}
