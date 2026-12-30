import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'captcha.dart';
import 'models.dart';

class AdminSnapshot {
  const AdminSnapshot({
    required this.drivers,
    required this.reports,
    required this.complaints,
    required this.ratings,
    required this.fareClassClaims,
    required this.rides,
    required this.boundaries,
    this.driverCancellations = const [],
    this.archived = const [],
  });

  final List<Driver> drivers;
  final List<SafetyReport> reports;
  final List<Complaint> complaints;
  final List<TripRating> ratings;
  final List<FareClassClaim> fareClassClaims;
  final List<Ride> rides;
  final List<Boundary> boundaries;
  final List<DriverCancellation> driverCancellations;
  final List<ArchivedRecord> archived;
}

/// LGU-only, loaded on demand by AdminsScreen rather than on every refresh.
class AdminAccountsSnapshot {
  const AdminAccountsSnapshot({
    required this.accounts,
    required this.invites,
    required this.todaZoneOptions,
  });

  final List<AdminAccount> accounts;
  final List<AdminInvite> invites;
  final List<(String id, String name)> todaZoneOptions;
}

/// Redeems the one link this console accepts a session from: the
/// password-reset link it asked for (see [SupabaseAdminRepository.sendPasswordReset]).
///
/// supabase_flutter's own handling is switched off in main.dart because it
/// also takes an `access_token`/`refresh_token` pair from any URL and replaces
/// the signed-in session with it, so a crafted link could sign an
/// administrator's browser into somebody else's account. A `code` is only
/// exchanged together with the verifier this browser stored when it requested
/// the reset, so a link made anywhere else is refused.
///
/// Returns true only when a reset link was exchanged just now. The reset page
/// needs that, not just a session: an administrator who is already signed in
/// has a session too, and opening /reset-password must not let whoever is at
/// that browser set a new password without the current one.
Future<bool> redeemResetLink(Uri uri, GoTrueClient auth) async {
  final code = uri.queryParameters['code'];
  if (uri.path != '/reset-password' || code == null) return false;
  try {
    final exchanged = await auth.exchangeCodeForSession(code);
    return exchanged.redirectType == AuthChangeEvent.passwordRecovery.name;
  } on AuthException {
    // Expired, already used, or not requested from this browser. The reset
    // page then says the link has expired.
    return false;
  }
}

class SupabaseAdminRepository {
  SupabaseAdminRepository(this.client, {this.captcha = captchaToken});

  final SupabaseClient client;

  /// Asked for a fresh token before each request Auth's CAPTCHA would gate.
  final Future<String?> Function() captcha;
  RealtimeChannel? _channel;
  Timer? _refreshDebounce;
  Timer? _refreshDeadline;
  // After a full snapshot, realtime changes wait this long before the next
  // one. At thousands of riders trips change several times a second, and
  // each snapshot is a dozen queries per open console tab. SOS, rejoin,
  // focus and the minute poll still load at once.
  static const realtimeReloadGap = Duration(seconds: 5);
  Timer? _reloadCooldown;
  VisiblePoll? _recovery;

  bool get hasSession => client.auth.currentSession != null;

  /// Self-service email password reset -- staff are always email-bound now
  /// (direct promotion and the invite flow, both require a real
  /// address), so a server-verified admin-to-admin reset workflow is no
  /// longer needed for this. Supabase does not reveal whether the address
  /// belongs to an account either way, matching how every other auth
  /// surface in this project avoids account-enumeration.
  ///
  /// The email link returns to this console's /reset-password page, where
  /// the person chooses a new password (see ResetPasswordScreen). The URL must
  /// be in Supabase Auth's allowed redirect URLs; otherwise Supabase falls
  /// back to the project's Site URL.
  Future<void> sendPasswordReset(String email) async {
    await client.auth.resetPasswordForEmail(
      email.trim(),
      redirectTo: kIsWeb ? '${Uri.base.origin}/reset-password' : null,
      captchaToken: await captcha(),
    );
  }

  /// Sets the new password with the short-lived recovery session from the
  /// reset link, then ends that session so the person signs in normally.
  Future<void> completePasswordReset(String newPassword) async {
    await client.auth.updateUser(UserAttributes(password: newPassword));
    await client.auth.signOut();
  }

  Future<AdminSession> signIn({
    required String email,
    required String password,
  }) async {
    final result = await client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
      captchaToken: await captcha(),
    );
    final user = result.user;
    if (user == null) {
      throw StateError('Sign-in did not return an administrator account.');
    }
    try {
      return await _resolveSession(user);
    } catch (_) {
      await client.auth.signOut();
      rethrow;
    }
  }

  Future<AdminSession> restoreSession() async {
    final user = client.auth.currentUser;
    if (user == null) throw StateError('No administrator session exists.');
    return _resolveSession(user);
  }

  Future<AdminSession> _resolveSession(User user) async {
    // Side by side: neither needs the other's answer, and someone is waiting
    // on the sign-in button for both.
    final (profile, result) = await (
      client
          .from('profiles')
          .select('id, role, display_name, status, avatar_path')
          .eq('id', user.id)
          .single(),
      client.rpc('get_admin_scope'),
    ).wait;
    if (result is! Map) {
      throw StateError('Administrator scope could not be verified.');
    }
    final scope = Map<String, dynamic>.from(result);
    final adminRole = scope['admin_role']?.toString();
    if (adminRole != 'lgu' && adminRole != 'toda') {
      throw StateError('Administrator scope is not recognized.');
    }

    String? todaZoneId;
    String? toda;
    if (adminRole == 'toda') {
      todaZoneId = scope['toda_zone_id']?.toString();
      if (todaZoneId == null || todaZoneId.isEmpty) {
        throw StateError('No TODA jurisdiction is assigned to this account.');
      }
      final zone = await client
          .from('toda_zones')
          .select('name')
          .eq('id', todaZoneId)
          .single();
      toda = zone['name']?.toString();
    }

    return AdminSession.fromProfile(
      profile,
      email: user.email,
      adminRole: adminRole,
      todaZoneId: todaZoneId,
      toda: toda,
    );
  }

  /// [session] with a link to its profile photo. Asked for after the console
  /// is open, because the photo is decoration and the link costs a request.
  Future<AdminSession> withAvatar(AdminSession session) async =>
      session.withAvatarUrl(await _signedAvatarUrl(session.avatarPath));

  /// A fresh signed URL for [avatarPath], or null when there is no photo or
  /// minting one fails -- mirrors apps/mobile's own
  /// SupabaseAuthRepository._signedAvatarUrl exactly: an unreadable avatar
  /// must never block the rest of session resolution.
  Future<String?> _signedAvatarUrl(String? avatarPath) async {
    if (avatarPath == null || avatarPath.isEmpty) return null;
    try {
      return await client.storage
          .from('profile-photos')
          .createSignedUrl(avatarPath, 300);
    } on StorageException {
      return null;
    }
  }

  /// Uploads a new profile photo for the signed-in admin. Same bucket/path
  /// shape as apps/mobile's own uploadProfilePhoto -- profile-photos'
  /// Storage RLS is role-agnostic (any authenticated user owns their own
  /// auth.uid() folder), so nothing new was needed server-side for this.
  Future<String> uploadProfilePhoto({
    required List<int> bytes,
    required String fileExtension,
  }) async {
    final user = client.auth.currentUser;
    if (user == null) {
      throw StateError('Sign in again to change your photo.');
    }
    final path =
        '${user.id}/${DateTime.now().millisecondsSinceEpoch}.$fileExtension';
    try {
      await client.storage
          .from('profile-photos')
          .uploadBinary(path, Uint8List.fromList(bytes));
    } on StorageException catch (error) {
      throw StateError(
        error.message.isEmpty
            ? 'Could not upload that photo. Try again.'
            : error.message,
      );
    }
    return path;
  }

  /// Points profiles.avatar_path at the newly uploaded photo and returns a
  /// freshly resolved session (mints the new signed URL the UI displays) --
  /// same re-read-rather-than-patch shape apps/mobile's own
  /// updateAvatarPath uses.
  Future<AdminSession> updateAvatarPath(String path) async {
    final user = client.auth.currentUser;
    if (user == null) {
      throw StateError('Sign in again to change your photo.');
    }
    try {
      await client
          .from('profiles')
          .update({'avatar_path': path})
          .eq('id', user.id);
    } on PostgrestException {
      throw StateError('Could not save your photo. Try again.');
    }
    return withAvatar(await _resolveSession(user));
  }

  Future<void> updateOwnPassword({
    required String expectedUserId,
    required String email,
    required String currentPassword,
    required String newPassword,
  }) async {
    final result = await client.auth.signInWithPassword(
      email: email,
      password: currentPassword,
      captchaToken: await captcha(),
    );
    if (result.user?.id != expectedUserId) {
      await client.auth.signOut();
      throw StateError('Administrator identity changed during confirmation.');
    }
    await client.auth.updateUser(UserAttributes(password: newPassword));
  }

  Future<AdminSnapshot> load(AdminSession session) async {
    // The functions below only read (all STABLE), so they go as GETs: postgrest
    // sends a GET again after a dropped connection, but never a POST, and one
    // dropped call here used to fail the whole dashboard until Retry.
    final results = await Future.wait<dynamic>([
      client.rpc('admin_list_drivers', params: const {}, get: true),
      client
          .from('trips')
          .select(
            'id, driver_id, toda_zone_id, status, requested_at, '
            'pickup_label, destination_label, rider_display_name, '
            'driver_display_name, toda_name, updated_at, cancellation_reason',
          )
          .order('requested_at', ascending: false)
          .limit(100),
      client
          .from('driver_availability')
          .select(
            'driver_id, toda_zone_id, is_online, latitude, longitude, updated_at',
          ),
      loadSafetyReports(),
      client.from('toda_zones').select('id, name, boundary'),
      client
          .from('driver_documents')
          .select(
            'id, driver_id, document_type, status, storage_path, '
            'expires_on, sent_by_driver',
          ),
      client
          .from('complaints')
          .select(
            'id, trip_id, toda_zone_id, complainant_role, '
            'complainant_display_name, respondent_display_name, toda_name, '
            'category, description, status, admin_note, created_at, '
            'updated_at, respondent_id, complaint_answers(statement), '
            'commuter_strikes(status, paused_until)',
          )
          .order('created_at', ascending: false)
          .limit(100),
      client
          .from('trip_ratings')
          .select(
            'id, trip_id, toda_zone_id, toda_name, rater_role, '
            'rater_display_name, ratee_display_name, stars, comment, created_at',
          )
          .order('created_at', ascending: false)
          .limit(100),
      client.rpc('archived_records_json', params: const {}, get: true),
      client.rpc('account_flags', params: const {}, get: true),
      client.rpc('driver_average_ratings', params: const {}, get: true),
      // Always last in this list: RLS on fare_class_claims (is_admin() only,
      // no TODA scoping -- commuters have no TODA affiliation to scope by)
      // already returns zero rows for a TODA-scoped admin, so no client-side
      // role branch is needed for these rows.
      client
          .from('fare_class_claims')
          .select(
            'id, claimant_display_name, requested_class, id_photo_path, '
            'status, rejection_reason, created_at',
          )
          .order('created_at', ascending: false)
          .limit(100),
    ]);

    final driverRows = _rows(results[0]);
    final tripRows = _rows(results[1]);
    final availabilityRows = _rows(results[2]);
    final reports = results[3] as List<SafetyReport>;
    final zoneRows = _rows(results[4]);
    final documentRows = _rows(results[5]);
    final complaintRows = _rows(results[6]);
    final ratingRows = _rows(results[7]);
    final fareClassClaimRows = _rows(results.last);
    final averages = {
      for (final row in _rows(results[results.length - 2]))
        row['driver_id'].toString(): row,
    };
    final flags = {
      for (final row in _rows(results[results.length - 3]))
        row['profile_id'].toString(): row,
    };
    final locations = {
      for (final row in availabilityRows) row['driver_id'].toString(): row,
    };
    final documentStatuses = <String, Map<String, String>>{};
    final documentIds = <String, Map<String, String>>{};
    final documentPaths = <String, Map<String, String>>{};
    final documentNotes = <String, Map<String, String>>{};
    final documentDates = <String, Map<String, String>>{};
    for (final row in documentRows) {
      final driverId = row['driver_id']?.toString();
      final type = row['document_type']?.toString();
      if (driverId == null || type == null) continue;
      (documentStatuses[driverId] ??= {})[type] =
          row['status']?.toString() ?? 'pending';
      final documentId = row['id']?.toString();
      if (documentId != null) (documentIds[driverId] ??= {})[type] = documentId;
      final path = row['storage_path']?.toString();
      if (path != null) (documentPaths[driverId] ??= {})[type] = path;
      if (row['expires_on'] case final String day) {
        (documentDates[driverId] ??= {})[type] = day;
      }
      final notes = [if (row['sent_by_driver'] == true) 'Sent by the driver'];
      if (notes.isNotEmpty) {
        (documentNotes[driverId] ??= {})[type] = notes.join(' · ');
      }
    }

    // Known limit: only sees driver cancellations among the 100 most recent
    // trips; query them separately if volume outgrows that.
    final weekAgo = DateTime.now().subtract(const Duration(days: 7));
    final driverCancellations = <DriverCancellation>[
      for (final row in tripRows)
        if (row['status'] == 'cancelled_by_driver')
          if (DateTime.tryParse(row['updated_at']?.toString() ?? '')?.toLocal()
              case final at? when at.isAfter(weekAgo))
            DriverCancellation(
              driver: row['driver_display_name']?.toString() ?? 'Driver',
              toda: row['toda_name']?.toString() ?? 'Assigned TODA',
              reason: driverCancelReasonLabel(
                row['cancellation_reason']?.toString(),
              ),
              at: at,
            ),
    ];

    final rides = <Ride>[];
    for (final row in tripRows) {
      if (!isActiveTripStatus(row['status']?.toString())) {
        continue;
      }
      rides.add(
        Ride.fromRow(
          row,
          availability: locations[row['driver_id']?.toString()],
        ),
      );
    }

    return AdminSnapshot(
      archived: [
        for (final row in _rows(results[results.length - 4]))
          ArchivedRecord.fromRow(row),
      ],
      drivers: [
        for (final row in driverRows)
          Driver.fromRow({
            ...row,
            // Keep both map pins and their watermark on the same row. The RPC
            // remains authoritative for freshness-adjusted online status.
            'latitude': locations[row['driver_id']?.toString()]?['latitude'],
            'longitude': locations[row['driver_id']?.toString()]?['longitude'],
            'availability_updated_at':
                locations[row['driver_id']?.toString()]?['updated_at'],
            'updated_at':
                locations[row['driver_id']?.toString()]?['updated_at'] ??
                row['updated_at'],
            'document_statuses':
                documentStatuses[row['driver_id']?.toString()] ??
                const <String, String>{},
            'document_ids':
                documentIds[row['driver_id']?.toString()] ??
                const <String, String>{},
            'document_paths':
                documentPaths[row['driver_id']?.toString()] ??
                const <String, String>{},
            'rating': averages[row['driver_id']?.toString()],
            'suspended_until':
                flags[row['driver_id']?.toString()]?['suspended_until'],
            'document_expiries': [
              for (final document in documentRows)
                if (document['driver_id'] == row['driver_id'] &&
                    document['status'] == 'approved')
                  ?document['expires_on'],
            ],
            'document_dates':
                documentDates[row['driver_id']?.toString()] ??
                const <String, String>{},
            'document_notes':
                documentNotes[row['driver_id']?.toString()] ??
                const <String, String>{},
          }),
      ],
      reports: reports,
      complaints: [
        for (final row in complaintRows)
          Complaint.fromRow({
            ...row,
            'flags': flags[row['respondent_id']?.toString()],
          }),
      ],
      ratings: [for (final row in ratingRows) TripRating.fromRow(row)],
      fareClassClaims: [
        for (final row in fareClassClaimRows) FareClassClaim.fromRow(row),
      ],
      rides: rides,
      driverCancellations: driverCancellations,
      boundaries: _boundaries(zoneRows),
    );
  }

  Future<AccountRules> loadAccountRules() async => AccountRules.fromRow(
    await client
        .from('account_rule_settings')
        .select('pause_hours, strikes_to_review')
        .single(),
  );

  Future<void> saveAccountRules(AccountRules rules) => client.rpc(
    'set_account_rules',
    params: {
      'p_unpaid_fare_hours': rules.unpaidFareHours,
      'p_damage_hours': rules.damageHours,
      'p_strikes_to_review': rules.strikesToReview,
    },
  );

  /// Suspends any account until [until], or until an administrator lifts it.
  Future<void> suspendAccount(
    String profileId, {
    required DateTime? until,
    required String reason,
  }) => client.rpc(
    'admin_suspend_profile',
    params: {
      'p_profile_id': profileId,
      'p_until': until?.toUtc().toIso8601String(),
      'p_reason': reason.trim(),
    },
  );

  /// Read on its own as well as with everything else, so a missed live event
  /// costs seconds and one small request, not a report.
  Future<List<SafetyReport>> loadSafetyReports() async {
    final rows = await client
        .from('sos_reports')
        .select(
          'id, trip_id, toda_zone_id, reporter_role, reason, status, priority, '
          'latitude, longitude, reporter_display_name, driver_display_name, '
          'toda_name, created_at, updated_at, admin_note, after_trip, '
          'trips(driver_id)',
        )
        .order('created_at', ascending: false)
        .limit(100);
    return [for (final row in rows) SafetyReport.fromRow(row)];
  }

  Future<Map<String, DateTime>> loadReportedChatIndex(
    AdminSession session,
  ) async {
    if (session.role != AdminRole.lgu) {
      throw StateError('Reported conversations are restricted to LGU review.');
    }
    final rows = await client
        .from('reported_trip_chats')
        .select('id, created_at')
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(50);
    return {
      for (final row in rows)
        row['id'] as String: DateTime.parse(row['created_at'] as String),
    };
  }

  Future<List<ReportedTripChat>> loadReportedChats(
    AdminSession session,
    List<String> ids,
  ) async {
    if (session.role != AdminRole.lgu) {
      throw StateError(
        'Reported conversations can only be reviewed by an LGU administrator.',
      );
    }
    if (ids.isEmpty) return const [];
    final rows = await client
        .from('reported_trip_chats')
        .select(
          'id, trip_id, reporter_id, reason, messages, consented_at, created_at, '
          'trips(rider_id, driver_id, rider_display_name, driver_display_name, toda_name)',
        )
        .inFilter('id', ids)
        .limit(50);
    final reports = <ReportedTripChat>[];
    for (final row in rows) {
      try {
        reports.add(ReportedTripChat.fromRow(row));
      } on FormatException {
        // Refuse to render malformed or non-consented conversation snapshots.
      }
    }
    return reports;
  }

  void subscribe({
    required AdminSession session,
    required VoidCallback onDataChanged,
    required ValueChanged<String?> onSafetyInserted,
    required VoidCallback onSafetyRecovery,
    required ValueChanged<AvailabilityPatch> onAvailabilityChanged,
  }) {
    _removeChannel();
    final channel = client.channel('admin-console:${session.userId}');
    _channel = channel;
    var pendingReload = false, pendingSafety = false;
    void flush({bool now = false}) {
      if (!identical(_channel, channel)) return;
      _cancelDebounce();
      // A full snapshot went out less than realtimeReloadGap ago: read the
      // safety feed now and leave the snapshot to the end of the gap.
      final hold = !now && pendingReload && _reloadCooldown != null;
      final reload = pendingReload && !hold, safety = pendingSafety;
      pendingSafety = false;
      if (!hold) pendingReload = false;
      if (safety) onSafetyRecovery();
      if (reload) {
        _reloadCooldown?.cancel();
        _reloadCooldown = Timer(realtimeReloadGap, () {
          _reloadCooldown = null;
          if (pendingReload) flush(now: true);
        });
        onDataChanged();
      }
    }

    void reload({bool safety = false}) {
      pendingReload = true;
      pendingSafety |= safety;
      flush(now: true);
    }

    void queueReload({bool availabilityOnly = false}) {
      pendingReload |= !availabilityOnly;
      // Old full snapshots also recovered a missed SOS on every heartbeat.
      // Preserve that opportunity with the same short debounce, but read
      // just the safety feed when the location patch needs no snapshot.
      pendingSafety |= availabilityOnly;
      _refreshDeadline ??= Timer(const Duration(seconds: 1), flush);
      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(const Duration(milliseconds: 180), flush);
    }

    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'driver_availability',
      callback: (event) {
        if (!identical(_channel, channel)) return;
        final patch = _availability(event);
        if (patch == null) {
          queueReload();
        } else {
          onAvailabilityChanged(patch);
          queueReload(availabilityOnly: true);
        }
      },
    );
    for (final table in const [
      'trips',
      'driver_profiles',
      'driver_documents',
      'sos_reports',
      'complaints',
      'trip_ratings',
      // fare_class_claims/driver_invites added 9 Sep 2026 -- the owner
      // reported a driver's enrolled status and a submitted discount claim
      // both needing a manual page reload to appear. driver_profiles was
      // already covered; these two were not.
      'fare_class_claims',
      'driver_invites',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (payload) {
          if (!identical(_channel, channel)) return;
          if (table == 'sos_reports' &&
              payload.eventType == PostgresChangeEvent.insert) {
            onSafetyInserted(payload.newRecord['id']?.toString());
            reload(safety: true);
          } else {
            queueReload();
          }
        },
      );
    }
    var joined = false;
    _recovery = VisiblePoll(const Duration(minutes: 1), reload);
    channel.subscribe((status, _) {
      if (status != RealtimeSubscribeStatus.subscribed) return;
      // Whatever happened while the connection was down was never announced.
      if (joined) reload();
      joined = true;
    });
  }

  static AvailabilityPatch? _availability(PostgresChangePayload event) {
    if (event.errors != null &&
        !(event.errors is List && (event.errors as List).isEmpty)) {
      return null;
    }
    final deleted = event.eventType == PostgresChangeEvent.delete;
    final row = deleted ? event.oldRecord : event.newRecord;
    final id = row['driver_id'];
    if (id is! String || id.isEmpty) return null;
    if (deleted) {
      return event.commitTimestamp.millisecondsSinceEpoch <= 0
          ? null
          : AvailabilityPatch(id: id, at: event.commitTimestamp, deleted: true);
    }
    final at = DateTime.tryParse(row['updated_at']?.toString() ?? '');
    final online = row['is_online'];
    final zone = row['toda_zone_id'];
    final lat = row['latitude'], lng = row['longitude'];
    if (at == null ||
        online is! bool ||
        zone is! String ||
        !row.containsKey('latitude') ||
        !row.containsKey('longitude') ||
        (lat != null && lat is! num) ||
        (lng != null && lng is! num)) {
      return null;
    }
    if (online) {
      // admin_list_drivers also tests the driver's last_seen_at against a
      // configurable 30..900s window. A raw online flag alone is not enough.
      // At ambiguous ages use the RPC rather than guessing the setting.
      final seen = DateTime.tryParse(row['last_seen_at']?.toString() ?? '');
      if (seen == null) return null;
      const minimumFreshWindow = Duration(seconds: 30);
      final ageAtCommit = event.commitTimestamp.difference(seen);
      // A queued event can have been fresh on the server but no longer be
      // fresh when the tab wakes. Large client clock skew is also ambiguous.
      final ageOnArrival = DateTime.now().difference(seen);
      if (ageAtCommit.isNegative ||
          ageAtCommit >= minimumFreshWindow ||
          ageOnArrival.abs() >= minimumFreshWindow) {
        return null;
      }
    }
    return AvailabilityPatch(
      id: id,
      at: at,
      zone: zone,
      online: online,
      latitude: (lat as num?)?.toDouble(),
      longitude: (lng as num?)?.toDouble(),
    );
  }

  Future<void> updateDriver({
    required Driver driver,
    required DriverStatus status,
    required String reason,
    required AdminSession session,
    DateTime? until,
  }) async {
    if (status == DriverStatus.suspended) {
      if (session.role != AdminRole.lgu) {
        throw StateError('Only an LGU administrator can suspend a driver.');
      }
      await suspendAccount(driver.id, until: until, reason: reason);
      return;
    }
    if (driver.status == DriverStatus.suspended &&
        status == DriverStatus.approved) {
      if (session.role != AdminRole.lgu) {
        throw StateError('Only an LGU administrator can reinstate a driver.');
      }
      await client.rpc(
        'admin_set_profile_status',
        params: {
          'p_profile_id': driver.id,
          'p_status': 'active',
          'p_reason': reason.trim(),
        },
      );
      return;
    }

    final decision = switch (status) {
      DriverStatus.approved => 'approve',
      _ => throw StateError('This driver transition is not available.'),
    };
    await client.rpc(
      'admin_review_scoped_driver',
      params: {
        'p_driver_id': driver.id,
        'p_decision': decision,
        'p_reason': reason.trim(),
      },
    );
  }

  Future<void> updateDriverName({
    required String driverId,
    required String firstName,
    required String lastName,
    String? reason,
  }) async {
    await client.rpc(
      'admin_update_driver_name',
      params: {
        'p_driver_id': driverId,
        'p_first_name': firstName.trim(),
        'p_last_name': lastName.trim(),
        'p_reason': reason?.trim(),
      },
    );
  }

  Future<void> updateDriverRecord({
    required String driverId,
    required String firstName,
    required String lastName,
    required String plateNumber,
    required String bodyNumber,
    required String todaZoneId,
    DateTime? licenseExpiresOn,
  }) async {
    await client.rpc(
      'admin_update_driver_record',
      params: {
        'p_driver_id': driverId,
        'p_first_name': firstName.trim(),
        'p_last_name': lastName.trim(),
        'p_plate_number': plateNumber.trim(),
        'p_body_number': bodyNumber.trim(),
        'p_toda_zone_id': todaZoneId,
        'p_license_expires_on': licenseExpiresOn == null
            ? null
            : '${licenseExpiresOn.year.toString().padLeft(4, '0')}-${licenseExpiresOn.month.toString().padLeft(2, '0')}-${licenseExpiresOn.day.toString().padLeft(2, '0')}',
      },
    );
  }

  /// Nothing happens when somebody else already took the report up.
  Future<bool> acknowledgeNewReport(String reportId) => client.rpc<bool>(
    'acknowledge_new_sos',
    params: {'p_report_id': reportId},
  );

  /// LGU-only RLS, and only the first matching audit entry for this report.
  Future<({String? actor, DateTime at})?> firstSosAck(
    String id,
    AdminSession session,
  ) async {
    if (session.role != AdminRole.lgu) throw StateError('LGU-only audit log.');
    final row = await client
        .from('admin_audit_logs')
        .select(
          'created_at,actor:profiles!admin_audit_logs_actor_id_fkey(display_name)',
        )
        .eq('action', 'safety.acknowledged')
        .eq('metadata->>report_id', id)
        .order('created_at', ascending: true)
        .order('id', ascending: true)
        .limit(1)
        .maybeSingle();
    if (row == null) return null;
    final at = DateTime.parse(row['created_at'] as String).toLocal();
    final name = (row['actor'] as Map?)?['display_name'] as String?;
    return (actor: name, at: at);
  }

  Future<void> archiveRecord(String kind, String id, String reason) =>
      client.rpc(
        'archive_record',
        params: {'p_kind': kind, 'p_record_id': id, 'p_reason': reason},
      );

  Future<void> restoreRecord(String kind, String id) =>
      client.rpc('restore_record', params: {'p_kind': kind, 'p_record_id': id});

  /// One page, newest first. [after] is the last line already shown, or a
  /// moment to start from.
  Future<List<AuditEntry>> loadAuditLog({
    String? kind,
    String search = '',
    ({DateTime at, String? id})? after,
  }) async => [
    for (final row in _rows(
      await client.rpc(
        'audit_log',
        params: {
          'p_kind': kind,
          'p_search': search,
          'p_before': after?.at.toUtc().toIso8601String(),
          'p_before_id': after?.id,
          'p_limit': auditPageSize,
        },
      ),
    ))
      AuditEntry.fromRow(row),
  ];
  static const auditPageSize = 50;

  /// Reactivates an account of either kind before its suspension ends.
  Future<void> liftSuspension(String profileId) => client.rpc(
    'admin_set_profile_status',
    params: {
      'p_profile_id': profileId,
      'p_status': 'active',
      'p_reason': 'Lifted by an administrator.',
    },
  );

  Future<void> updateSafetyReport({
    required String reportId,
    required ReportStatus status,
    required String note,
    required AdminSession session,
    String? expectedUpdatedAt,
  }) async {
    if (session.role != AdminRole.lgu) {
      throw StateError('TODA administrators have read-only safety access.');
    }
    if (status == ReportStatus.acknowledged) {
      throw ArgumentError(
        'Use acknowledgeNewReport for the first acknowledgment.',
      );
    }
    await client.rpc(
      'update_sos_status',
      params: {
        'p_report_id': reportId,
        'p_status': reportStatusToServer(status),
        'p_note': note.trim(),
        'p_expected_updated_at': ?expectedUpdatedAt,
      },
    );
  }

  // Unlike updateSafetyReport(), both LGU and TODA-scoped admins may act --
  // "driver was late" is exactly the kind of thing a TODA officer should
  // resolve locally, not escalate. update_complaint_status() (server-side)
  // already enforces is_admin() regardless of scope.
  Future<void> updateComplaint({
    required String complaintId,
    required ReportStatus status,
    required String note,
    String? expectedUpdatedAt,
  }) async {
    await client.rpc(
      'update_complaint_status',
      params: {
        'p_complaint_id': complaintId,
        'p_status': reportStatusToServer(status),
        'p_note': note.trim(),
        'p_expected_updated_at': ?expectedUpdatedAt,
      },
    );
  }

  Future<void> reviewFareClassClaim({
    required String claimId,
    required bool approve,
    String? rejectionReason,
  }) async {
    await client.rpc(
      'review_fare_class_claim',
      params: {
        'p_claim_id': claimId,
        'p_approve': approve,
        'p_rejection_reason': rejectionReason?.trim(),
      },
    );
  }

  /// Deletes a rejected claim and its ID photo. The photo goes first, and
  /// delete_fare_class_claim() refuses while it is still stored: with the
  /// row gone, nothing would point at the photo any more.
  Future<void> deleteFareClassClaim({
    required String claimId,
    required String idPhotoPath,
  }) async {
    if (idPhotoPath.isNotEmpty) {
      await client.storage.from('discount-eligibility-ids').remove([
        idPhotoPath,
      ]);
    }
    await client.rpc(
      'delete_fare_class_claim',
      params: {'p_claim_id': claimId},
    );
  }

  /// A short-lived signed URL for a submitted ID photo. Never a public read
  /// grant -- `discount_id_select_own_or_admin`'s RLS policy on
  /// `storage.objects` is what actually decides an admin may read this
  /// specific path, exactly the same gate the commuter's own client-side read
  /// of their own photo goes through.
  Future<String> fareClassClaimPhotoUrl(String path) async {
    final signed = await client.storage
        .from('discount-eligibility-ids')
        .createSignedUrl(path, 300);
    return signed;
  }

  /// A short-lived signed URL for a driver's uploaded document -- same
  /// shape as fareClassClaimPhotoUrl, gated by
  /// driver_documents_photos_select_own_or_admin instead.
  Future<String> driverDocumentPhotoUrl(
    String path, {
    bool download = false,
  }) async {
    final signed = await client.storage
        .from('driver-documents')
        .createSignedUrl(
          path,
          300,
          download: download ? DownloadBehavior.withOriginalName : null,
        );
    return signed;
  }

  /// Uploads (or replaces) a driver's document on their behalf: the file
  /// goes to Storage first, then admin_upsert_driver_document() records
  /// the path -- that RPC is what actually resets status to pending and
  /// writes the audit row, not this method. Path convention matches
  /// profile-photos: {driver_id}/{document_type}-{timestamp}.{ext}.
  /// Answers which document it became and where its file is.
  Future<({String id, String path})> uploadDriverDocument({
    required String driverId,
    required String documentType,
    required Uint8List bytes,
    required String fileExtension,
    required String contentType,
  }) async {
    final path =
        '$driverId/$documentType-${DateTime.now().millisecondsSinceEpoch}.$fileExtension';
    await client.storage
        .from('driver-documents')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: contentType),
        )
        // A stalled connection never answers. Ten megabytes over a weak
        // signal still fits in this.
        .timeout(const Duration(minutes: 2));
    final row = await client.rpc(
      'admin_upsert_driver_document',
      params: {
        'p_driver_id': driverId,
        'p_document_type': documentType,
        'p_storage_path': path,
      },
    );
    return (id: (row as Map)['id'].toString(), path: path);
  }

  Future<void> setDocumentExpiry({
    required String documentId,
    required String storagePath,
    required DateTime expiresOn,
  }) => client.rpc(
    'admin_set_document_expiry',
    params: {
      'p_document_id': documentId,
      'p_storage_path': storagePath,
      'p_expires_on': expiresOn.toIso8601String().substring(0, 10),
    },
  );

  Future<void> reviewDriverDocument({
    required String documentId,
    required String storagePath,
    required bool approve,
    String? rejectionReason,
  }) async {
    await client.rpc(
      'admin_review_driver_file',
      params: {
        'p_document_id': documentId,
        'p_storage_path': storagePath,
        'p_approve': approve,
        'p_rejection_reason': rejectionReason?.trim(),
      },
    );
  }

  /// LGU admin accounts, TODA admin accounts, pending invites, and the
  /// TODA-zone picker options for the invite dialog -- one on-demand load,
  /// not part of the main snapshot (see AdminAccountsSnapshot above).
  Future<AdminAccountsSnapshot> loadAdminAccounts() async {
    final results = await Future.wait<dynamic>([
      client
          .from('profiles')
          .select('id, first_name, last_name, email')
          .eq('role', 'admin')
          .eq('status', 'active'),
      client
          .from('admin_scopes')
          .select('admin_id, scope, toda_zone_id, toda_zones(name)'),
      client
          .from('admin_invites')
          .select(
            'id, email, scope, toda_zone_id, status, created_at, toda_zones(name)',
          )
          .eq('status', 'pending')
          .order('created_at', ascending: false),
      client
          .from('toda_zones')
          .select('id, name')
          .eq('is_active', true)
          .order('name'),
      // Traces each existing admin back to whoever invited them, for the
      // Admins screen's own accountability trail -- an account that
      // predates the invite system (e.g. a direct database promotion)
      // simply has no row here, which is correct, not a data gap.
      client
          .from('admin_invites')
          .select('accepted_user_id, invited_by')
          .eq('status', 'accepted'),
    ]);

    final profileRows = _rows(results[0]);
    final scopeRows = _rows(results[1]);
    final inviteRows = _rows(results[2]);
    final zoneRows = _rows(results[3]);
    final acceptedRows = _rows(results[4]);

    final scopeByAdmin = <String, Map<String, dynamic>>{
      for (final row in scopeRows) row['admin_id'].toString(): row,
    };
    final invitedByAdminId = <String, String>{
      for (final row in acceptedRows)
        if (row['accepted_user_id'] != null && row['invited_by'] != null)
          row['accepted_user_id'].toString(): row['invited_by'].toString(),
    };

    final accounts = [
      for (final row in profileRows)
        AdminAccount.fromRow(
          {...row, 'scope': scopeByAdmin[row['id'].toString()]?['scope']},
          toda:
              (scopeByAdmin[row['id'].toString()]?['toda_zones']
                      as Map?)?['name']
                  ?.toString(),
        ),
    ];
    final accountsById = {for (final account in accounts) account.id: account};

    return AdminAccountsSnapshot(
      accounts: [
        for (final account in accounts)
          AdminAccount(
            id: account.id,
            email: account.email,
            role: account.role,
            firstName: account.firstName,
            lastName: account.lastName,
            toda: account.toda,
            invitedByName: accountsById[invitedByAdminId[account.id]]?.name,
          ),
      ],
      invites: [
        for (final row in inviteRows)
          AdminInvite.fromRow(
            row,
            toda: (row['toda_zones'] as Map?)?['name']?.toString(),
          ),
      ],
      todaZoneOptions: [
        for (final row in zoneRows)
          (row['id'].toString(), row['name'].toString()),
      ],
    );
  }

  /// Sends an LGU or TODA admin invite by email. Calls the send-admin-invite
  /// Edge Function -- the RPC it wraps (admin_create_invite) cannot send
  /// email itself, and the Resend API key must never reach this client.
  Future<void> sendAdminInvite({
    required String email,
    required String scope,
    String? todaZoneId,
  }) async {
    try {
      await client.functions.invoke(
        'send-admin-invite',
        body: {'email': email, 'scope': scope, 'toda_zone_id': todaZoneId},
      );
    } on FunctionException catch (error) {
      throw StateError(
        _functionErrorMessage(error) ?? 'The invite could not be sent.',
      );
    }
  }

  Future<void> revokeAdminInvite(String inviteId) async {
    await client.rpc('admin_revoke_invite', params: {'p_invite_id': inviteId});
  }

  /// Turns another administrator back into an ordinary account (LGU only;
  /// never the caller). See admin_remove_admin (20260929020000).
  Future<void> removeAdmin(String adminId) async {
    try {
      await client.rpc('admin_remove_admin', params: {'p_admin_id': adminId});
    } on PostgrestException catch (error) {
      throw StateError(
        error.code == '22023'
            ? error.message
            : 'This administrator could not be removed.',
      );
    }
  }

  /// Resolves an invite token to its locked email for the public accept
  /// page. Called with the anon key -- no session exists yet.
  Future<String> lookupAdminInvite(String token) async {
    final rows = _rows(
      await client.rpc('admin_invite_lookup', params: {'p_token': token}),
    );
    final email = rows.isEmpty ? null : rows.first['email']?.toString();
    if (email == null || email.isEmpty) {
      throw StateError('This invite is invalid or has expired.');
    }
    return email;
  }

  /// Creates the invited administrator's account. Calls the
  /// accept-admin-invite Edge Function -- only the Auth Admin API can create
  /// this account, and it requires the service-role key this client never
  /// holds. Does not sign the caller in; the accept-invite screen does that
  /// itself afterwards via signIn(), the same one the login screen uses.
  Future<void> acceptAdminInvite({
    required String token,
    required String firstName,
    required String lastName,
    required String password,
  }) async {
    try {
      await client.functions.invoke(
        'accept-admin-invite',
        body: {
          'token': token,
          'first_name': firstName,
          'last_name': lastName,
          'password': password,
        },
      );
    } on FunctionException catch (error) {
      throw StateError(
        _functionErrorMessage(error) ?? 'The account could not be created.',
      );
    }
  }

  static String? _functionErrorMessage(FunctionException error) {
    final details = error.details;
    return details is Map ? details['error']?.toString() : null;
  }

  /// Existing-account candidates matching an email, for the "enroll driver"
  /// dialog's first step. Deliberately returns whatever
  /// admin_preview_driver_candidate() returns -- no uuid, a masked name --
  /// and does not decide anything; the caller (the dialog) shows this to
  /// the admin and asks them to confirm before promoting.
  Future<List<DriverCandidate>> previewDriverCandidate(String email) async {
    final rows = _rows(
      await client.rpc(
        'admin_preview_driver_candidate',
        params: {'p_email': email},
      ),
    );
    return [for (final row in rows) DriverCandidate.fromRow(row)];
  }

  /// Promotes an existing account to driver. p_confirm_value is the email
  /// re-typed by hand -- the RPC's own safeguard against a mistyped
  /// identifier silently promoting an uninvolved commuter, not something
  /// this method adds on top.
  Future<void> promoteCommuterToDriver({
    required String email,
    required String confirmValue,
    required String todaZoneId,
    String? bodyNumber,
    String? reason,
  }) async {
    await client.rpc(
      'admin_promote_commuter_to_driver',
      params: {
        'p_match_by': 'email',
        'p_email': email,
        'p_confirm_value': confirmValue,
        'p_toda_zone_id': todaZoneId,
        'p_body_number': bodyNumber,
        'p_reason': reason,
      },
    );
  }

  /// Sends a driver enrollment invite by email. Calls the
  /// send-driver-invite Edge Function -- the RPC it wraps
  /// (admin_create_driver_invite) cannot send email itself, and the Resend
  /// API key must never reach this client.
  Future<void> sendDriverInvite({
    required String email,
    required String todaZoneId,
    String? bodyNumber,
  }) async {
    try {
      await client.functions.invoke(
        'send-driver-invite',
        body: {
          'email': email,
          'toda_zone_id': todaZoneId,
          'body_number': bodyNumber,
        },
      );
    } on FunctionException catch (error) {
      throw StateError(
        _functionErrorMessage(error) ?? 'The invite could not be sent.',
      );
    }
  }

  Future<void> revokeDriverInvite(String inviteId) async {
    await client.rpc(
      'admin_revoke_driver_invite',
      params: {'p_invite_id': inviteId},
    );
  }

  /// Pending driver invites and the TODA-zone picker options for the
  /// enroll-driver dialog -- one on-demand load, not part of the main
  /// snapshot, same reasoning loadAdminAccounts() establishes.
  Future<({List<DriverInvite> invites, List<(String id, String name)> zones})>
  loadDriverInvites() async {
    final results = await Future.wait<dynamic>([
      client
          .from('driver_invites')
          .select(
            'id, email, toda_zone_id, body_number, status, created_at, toda_zones(name)',
          )
          .eq('status', 'pending')
          .order('created_at', ascending: false),
      client.from('toda_zones').select('id, name').order('name'),
    ]);

    final inviteRows = _rows(results[0]);
    final zoneRows = _rows(results[1]);

    return (
      invites: [
        for (final row in inviteRows)
          DriverInvite.fromRow(
            row,
            toda: (row['toda_zones'] as Map?)?['name']?.toString(),
          ),
      ],
      zones: [
        for (final row in zoneRows)
          (row['id'].toString(), row['name'].toString()),
      ],
    );
  }

  /// Resolves a driver invite token to its locked email and TODA zone
  /// name, for the public accept page. Called with the anon key -- no
  /// session exists yet.
  Future<({String email, String todaZoneName})> lookupDriverInvite(
    String token,
  ) async {
    final rows = _rows(
      await client.rpc('driver_invite_lookup', params: {'p_token': token}),
    );
    final email = rows.isEmpty ? null : rows.first['email']?.toString();
    final zone = rows.isEmpty ? null : rows.first['toda_zone_name']?.toString();
    if (email == null || email.isEmpty) {
      throw StateError('This invite is invalid or has expired.');
    }
    return (email: email, todaZoneName: zone ?? 'your TODA');
  }

  /// Creates the invited driver's account. Calls the accept-driver-invite
  /// Edge Function -- only the Auth Admin API can create this account, and
  /// it requires the service-role key this client never holds. Does not
  /// sign the driver in anywhere -- a driver account cannot open an
  /// admin_web session at all (see AcceptDriverInviteScreen).
  Future<void> acceptDriverInvite({
    required String token,
    required String displayName,
    required String mobileNumber,
    required String password,
  }) async {
    try {
      await client.functions.invoke(
        'accept-driver-invite',
        body: {
          'token': token,
          'display_name': displayName,
          'mobile_number': mobileNumber,
          'password': password,
        },
      );
    } on FunctionException catch (error) {
      throw StateError(
        _functionErrorMessage(error) ?? 'The account could not be created.',
      );
    }
  }

  Future<void> signOut() async {
    _removeChannel();
    await client.auth.signOut();
  }

  void dispose() => _removeChannel();

  void _cancelDebounce() {
    _refreshDeadline?.cancel();
    _refreshDeadline = null;
    _refreshDebounce?.cancel();
    _refreshDebounce = null;
  }

  void _removeChannel() {
    _cancelDebounce();
    _reloadCooldown?.cancel();
    _reloadCooldown = null;
    _recovery?.dispose();
    _recovery = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) unawaited(client.removeChannel(channel));
  }

  static List<Map<String, dynamic>> _rows(dynamic result) {
    if (result is! List) return const [];
    return [for (final row in result) Map<String, dynamic>.from(row as Map)];
  }

  static List<Boundary> _boundaries(List<Map<String, dynamic>> zones) {
    const colors = [0xFF1262D0, 0xFF2A79B8, 0xFF008578, 0xFF8555A4];
    final results = <Boundary>[];
    for (final zone in zones) {
      final coordinates = polygonBoundaryCoordinates(zone['boundary']);
      if (coordinates.length >= 4) {
        results.add(
          Boundary(
            zone['name'].toString(),
            colors[results.length % colors.length],
            coordinates,
          ),
        );
      }
    }
    return results;
  }
}

/// The web binding reports both document visibility and window focus changes.
class VisiblePoll with WidgetsBindingObserver {
  VisiblePoll(this.interval, this.poll) {
    WidgetsBinding.instance.addObserver(this);
    _schedule(WidgetsBinding.instance.lifecycleState);
  }
  final Duration interval;
  final VoidCallback poll;
  Timer? _timer;
  bool get visible => _timer != null;

  void _schedule(AppLifecycleState? state) {
    // Flutter web reports no lifecycle state until the tab first loses
    // focus or visibility, so treat an unknown state as a visible page.
    if (state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive) {
      _timer ??= Timer.periodic(interval, (_) => poll());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _schedule(state);
    if (state == AppLifecycleState.resumed) poll();
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _timer = null;
  }
}

/// Decodes PostGIS polygons for display only; dispatch remains server-trusted.
List<List<double>> polygonBoundaryCoordinates(dynamic geometry) {
  if (geometry is Map && geometry['coordinates'] is List) {
    final rings = geometry['coordinates'] as List;
    if (rings.isEmpty || rings.first is! List) return const [];
    return [
      for (final point in rings.first as List)
        if (point is List &&
            point.length >= 2 &&
            point[0] is num &&
            point[1] is num)
          [(point[0] as num).toDouble(), (point[1] as num).toDouble()],
    ];
  }
  if (geometry is! String) return const [];
  final hex = geometry.startsWith(r'\x') ? geometry.substring(2) : geometry;
  if (hex.length < 26 ||
      hex.length > 1000000 ||
      hex.length.isOdd ||
      !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
    return const [];
  }

  try {
    final bytes = Uint8List(hex.length ~/ 2);
    for (var index = 0; index < bytes.length; index++) {
      bytes[index] = int.parse(
        hex.substring(index * 2, index * 2 + 2),
        radix: 16,
      );
    }
    final data = ByteData.sublistView(bytes);
    final endian = switch (data.getUint8(0)) {
      0 => Endian.big,
      1 => Endian.little,
      _ => throw const FormatException('Invalid WKB byte order.'),
    };
    final type = data.getUint32(1, endian);
    if ((type & 0xFF) != 3) return const [];

    var offset = 5;
    if ((type & 0x20000000) != 0) offset += 4;
    final rings = data.getUint32(offset, endian);
    offset += 4;
    if (rings == 0) return const [];
    final points = data.getUint32(offset, endian);
    offset += 4;
    if (points < 4 || points > 50000) return const [];
    final dimensions =
        2 +
        ((type & 0x80000000) != 0 ? 1 : 0) +
        ((type & 0x40000000) != 0 ? 1 : 0);
    final coordinates = <List<double>>[];
    for (var point = 0; point < points; point++) {
      final longitude = data.getFloat64(offset, endian);
      final latitude = data.getFloat64(offset + 8, endian);
      if (!longitude.isFinite || !latitude.isFinite) return const [];
      coordinates.add([longitude, latitude]);
      offset += dimensions * 8;
    }
    return coordinates;
  } on RangeError {
    return const [];
  } on FormatException {
    return const [];
  }
}
