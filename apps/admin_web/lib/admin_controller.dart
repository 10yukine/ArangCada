import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_config.dart';
import 'models.dart';
import 'session.dart';
import 'supabase_admin_repository.dart';

final adminRepositoryProvider = Provider<SupabaseAdminRepository?>((ref) {
  if (!AdminAppConfig.isSupabaseConfigured) return null;
  try {
    final repository = SupabaseAdminRepository(Supabase.instance.client);
    ref.onDispose(repository.dispose);
    return repository;
  } on AssertionError {
    return null;
  } on StateError {
    return null;
  }
});

final adminProvider = NotifierProvider<AdminController, AdminState>(
  AdminController.new,
);

class AdminController extends Notifier<AdminState> {
  AdminSession? _connectedSession;
  bool _refreshing = false;
  bool _refreshPending = false;
  int _safetyRead = 0, _safetyApplied = 0, _safetyStatusRead = 0;
  final _periodicSafetySweep = _SafetySweep();
  final _heartbeatSafetySweep = _SafetySweep();
  final _seenSafetyIds = <String>{};
  final _pendingAcks = <String, Future<bool>>{};

  final _pendingLocations = <String, AvailabilityPatch>{};
  Map<String, AvailabilityPatch>? _snapshotEvents;
  Timer? _locationBatch;
  Map<String, DateTime> _chatIndex = {};
  int _chatRequest = 0;

  @override
  AdminState build() {
    ref.onDispose(_clearLiveWork);
    return emptyAdminState;
  }

  void _clearLiveWork() {
    _locationBatch?.cancel();
    _locationBatch = null;
    _pendingLocations.clear();
    _snapshotEvents = null;
    _safetyApplied = _safetyStatusRead = _safetyRead;
    _periodicSafetySweep.clear();
    _heartbeatSafetySweep.clear();
    _seenSafetyIds.clear();
    _pendingAcks.clear();
    _chatIndex = {};
    _chatRequest++;
  }

  /// The live repository for a write, or a clear error when there is no
  /// signed-in, connected administrator session to act with.
  SupabaseAdminRepository _live(String action) {
    final repository = ref.read(adminRepositoryProvider);
    if (!state.connected || repository == null) {
      throw StateError('$action requires a signed-in administrator session.');
    }
    return repository;
  }

  Future<void> connect(AdminSession session) async {
    if (!session.connected) {
      throw StateError('Only a signed-in administrator session can connect.');
    }
    if (ref.read(adminRepositoryProvider) == null) {
      throw StateError('The Supabase administrator connection is unavailable.');
    }
    _clearLiveWork();
    _connectedSession = session;
    state = const AdminState(
      drivers: [],
      reports: [],
      rides: [],
      boundaries: [],
      audit: [],
      connected: true,
      loading: true,
    );
    ref
        .read(adminRepositoryProvider)!
        .subscribe(
          session: session,
          onAvailabilityChanged: (patch) {
            if (ref.mounted && identical(_connectedSession, session)) {
              _queueLocation(session, patch);
            }
          },
          onDataChanged: () {
            if (!ref.mounted || !identical(_connectedSession, session)) return;
            // Also redraw ages on the visible minute tick if the network stalls.
            if (state.rides.isNotEmpty) state = state.copyWith();
            unawaited(_reloadAfterWrite());
            // driver_invites is LGU-only and not part of refresh()'s main
            // snapshot (see refreshDriverInvites()'s own header comment) --
            // needs its own call so the pending-invites panel live-updates
            // too, matching the fix for state.drivers/fareClassClaims above.
            if (session.role == AdminRole.lgu) {
              unawaited(refreshDriverInvites().catchError((_) {}));
            }
          },
          onSafetyInserted: (id) {
            if (ref.mounted &&
                identical(_connectedSession, session) &&
                (id == null || _seenSafetyIds.add(id))) {
              _notifyNewSafetyReport();
            }
          },
          onSafetyRecovery: () {
            if (ref.mounted && identical(_connectedSession, session)) {
              unawaited(_sweepSafetyReports(_heartbeatSafetySweep));
            }
          },
        );
    // Not waited for: the console opens at once and shows that its records are
    // loading. A failure here is not a failed sign-in either; refresh() records
    // the connection error and the dashboard offers Retry.
    unawaited(refresh().catchError((_) {}));
  }

  static void _keepNewest(
    Map<String, AvailabilityPatch> events,
    AvailabilityPatch patch,
  ) {
    final last = events[patch.id];
    if (last == null || patch.at.isAfter(last.at)) events[patch.id] = patch;
  }

  void _queueLocation(AdminSession session, AvailabilityPatch patch) {
    _keepNewest(_pendingLocations, patch);
    if (_snapshotEvents case final events?) _keepNewest(events, patch);
    _locationBatch ??= Timer(const Duration(seconds: 1), () {
      _locationBatch = null;
      var reload = false;
      final next = _patchLocations(
        state,
        _pendingLocations,
        session,
        () => reload = true,
      );
      _pendingLocations.clear();
      if (!identical(next, state)) state = next;
      if (reload) unawaited(_reloadAfterWrite());
    });
  }

  AdminState _patchLocations(
    AdminState source,
    Map<String, AvailabilityPatch> pending,
    AdminSession session,
    VoidCallback needsReload,
  ) {
    if (pending.isEmpty) return source;
    final applied = <String, AvailabilityPatch>{};
    final drivers = List.of(source.drivers);
    var matched = 0;
    for (var i = 0; i < drivers.length; i++) {
      final driver = drivers[i];
      final patch = pending[driver.id];
      if (patch == null) continue;
      matched++;
      final held = driver.availabilityUpdatedAt;
      if (held != null && !patch.at.isAfter(held)) continue;
      if ((!patch.deleted && patch.zone != driver.todaZoneId) ||
          (session.role == AdminRole.toda &&
              (session.todaZoneId == null ||
                  driver.todaZoneId != session.todaZoneId))) {
        needsReload();
        continue;
      }
      applied[driver.id] = patch;
      drivers[i] = driver.copyWith(availability: patch);
    }
    if (matched < pending.length) needsReload();
    if (applied.isEmpty) return source;
    return source.copyWith(
      drivers: drivers,
      rides: [
        for (final ride in source.rides)
          if (applied[ride.driverId] case final patch?)
            ride.withAvailability(patch)
          else
            ride,
      ],
    );
  }

  /// True while [session] is the account this console is connected as. Compared
  /// by account, not by object: a new profile photo makes a new session object
  /// for the same administrator.
  bool _isConnectedAs(AdminSession session) =>
      state.connected &&
      _connectedSession != null &&
      _connectedSession!.userId == session.userId;

  /// Reloads the records after a write the server has already accepted. A
  /// reload that fails must not be reported as the write failing: the person
  /// would do it a second time. refresh() puts the connection error on screen.
  Future<void> _reloadAfterWrite() async {
    try {
      await refresh();
    } catch (_) {}
  }

  Future<void> refresh() async {
    final session = _connectedSession;
    final repository = ref.read(adminRepositoryProvider);
    if (session == null || repository == null) return;
    if (_refreshing) {
      _refreshPending = true;
      return;
    }
    _refreshing = true;
    // Remember the pre-read watermark independently of events that arrive
    // while the requests are in flight (including primary-key-only deletes).
    final previous = {for (final d in state.drivers) d.id: d};
    final duringLoad = _snapshotEvents = Map.of(_pendingLocations);
    final safetyRead = ++_safetyRead;
    try {
      final snapshot = await repository
          .load(session)
          .timeout(const Duration(seconds: 45));
      if (!ref.mounted || _connectedSession != session) return;
      final put = {for (final r in snapshot.archived) '${r.kind}:${r.id}'};
      List<T> daily<T>(String kind, List<T> all, String Function(T) id) => [
        for (final record in all)
          if (!put.contains('$kind:${id(record)}')) record,
      ];
      final drivers = daily('driver', snapshot.drivers, (r) => r.id);
      for (var i = 0; i < drivers.length; i++) {
        final driver = drivers[i], old = previous[drivers[i].id];
        if (old == null || old.todaZoneId != driver.todaZoneId) continue;
        final held = old.availabilityUpdatedAt,
            loadedAt = driver.availabilityUpdatedAt;
        if (held == null) continue;
        if (loadedAt == null) {
          // A new snapshot with no row is authoritative: remove the pin, but
          // keep the watermark so a delayed event cannot resurrect it.
          drivers[i] = driver.copyWith(availabilityWatermark: held);
        } else if (held.isAfter(loadedAt)) {
          _keepNewest(
            duringLoad,
            AvailabilityPatch(
              id: old.id,
              at: held,
              zone: old.todaZoneId,
              online: old.online,
              latitude: old.latitude,
              longitude: old.longitude,
            ),
          );
        }
      }
      final safetyIsNewer = safetyRead > _safetyApplied;
      final reports = daily(
        'sos_report',
        safetyIsNewer ? snapshot.reports : state.reports,
        (r) => r.id,
      );
      if (safetyIsNewer) {
        _safetyApplied = safetyRead;
        _recordSafetyIds(reports, notify: !state.loading);
        _setSafetyStatus(safetyRead, down: false);
      }
      final loaded = state.copyWith(
        archived: snapshot.archived,
        drivers: drivers,
        reports: reports,
        complaints: daily('complaint', snapshot.complaints, (r) => r.id),
        ratings: daily('rating', snapshot.ratings, (r) => r.id),
        // Bug found by the owner, 9 Sep 2026: a real discount claim never
        // appeared on the Claims screen even after a page reload.
        // fareClassClaims was fetched into every AdminSnapshot from the
        // start, but never actually wired into state here -- ClaimsScreen
        // read state.fareClassClaims forever, which stayed at its
        // empty default.
        fareClassClaims: snapshot.fareClassClaims,
        rides: snapshot.rides,
        boundaries: snapshot.boundaries,
        driverCancellations: snapshot.driverCancellations,
        connected: true,
        loading: false,
        loadedOnce: true,
        clearConnectionError: true,
      );
      state = _patchLocations(loaded, duringLoad, session, () {});
    } catch (_) {
      if (ref.mounted && _connectedSession == session) {
        state = state.copyWith(
          loading: false,
          connectionError:
              'Connected records could not be refreshed. Check your administrator scope and deployed database migrations.',
        );
      }
      rethrow;
    } finally {
      if (identical(_snapshotEvents, duringLoad)) _snapshotEvents = null;
      _refreshing = false;
      if (ref.mounted && _refreshPending) {
        _refreshPending = false;
        unawaited(_reloadAfterWrite());
      }
    }
  }

  Future<void> disconnect() async {
    final session = _connectedSession;
    _clearLiveWork();
    _connectedSession = null;
    safetyFeedDown.value = false;
    if (session != null) await ref.read(adminRepositoryProvider)?.signOut();
    state = emptyAdminState;
  }

  void _notifyNewSafetyReport() {
    state = state.copyWith(unreadSafetyAlerts: state.unreadSafetyAlerts + 1);
    if (state.desktopAlerts) {
      unawaited(SystemSound.play(SystemSoundType.alert).catchError((_) {}));
    }
  }

  void _recordSafetyIds(List<SafetyReport> reports, {required bool notify}) {
    var unseen = false;
    for (final report in reports) {
      if (_seenSafetyIds.add(report.id)) unseen = true;
    }
    if (notify && unseen) _notifyNewSafetyReport();
  }

  void _setSafetyStatus(int read, {required bool down}) {
    if (read <= _safetyStatusRead) return;
    _safetyStatusRead = read;
    safetyFeedDown.value = down;
  }

  /// The independent 30-second check must not wait for a heartbeat read, and
  /// vice versa: the old full reload and the independent sweep could overlap.
  /// Within each lane, repeated requests coalesce into one fresh follow-up.
  Future<void> sweepSafetyReports() =>
      _sweepSafetyReports(_periodicSafetySweep);

  Future<void> _sweepSafetyReports(_SafetySweep lane) async {
    final session = _connectedSession;
    final repository = ref.read(adminRepositoryProvider);
    if (session == null || repository == null) return;
    if (lane.active != null) {
      lane.pending = true;
      return;
    }
    final sweep = lane.active = Object();
    final read = ++_safetyRead;
    bool current() =>
        ref.mounted &&
        identical(_connectedSession, session) &&
        identical(lane.active, sweep);
    try {
      final all = await repository.loadSafetyReports().timeout(
        const Duration(seconds: 15),
      );
      if (!current() || read <= _safetyApplied) return;
      _safetyApplied = read;
      _setSafetyStatus(read, down: false);
      final put = {
        for (final record in state.archived)
          if (record.kind == 'sos_report') record.id,
      };
      final reports = [
        for (final report in all)
          if (!put.contains(report.id)) report,
      ];
      final known = {for (final report in state.reports) report.id};
      _recordSafetyIds(reports, notify: true);
      final previous = state.reports;
      if (reports.length != previous.length ||
          Iterable<int>.generate(
            reports.length,
          ).any((i) => !reports[i].sameContentAs(previous[i]))) {
        state = state.copyWith(reports: reports);
      }
      if (reports.any((r) => !known.contains(r.id))) {
        unawaited(_reloadAfterWrite());
      }
    } catch (_) {
      if (current()) _setSafetyStatus(read, down: true);
    } finally {
      if (current()) {
        lane.active = null;
        if (lane.pending) {
          lane.pending = false;
          unawaited(_sweepSafetyReports(lane));
        }
      }
    }
  }

  void clearSafetyNotifications() =>
      state = state.copyWith(unreadSafetyAlerts: 0);

  List<Driver> scopedDrivers(AdminSession session) => state.drivers
      .where(
        (driver) =>
            session.role == AdminRole.lgu || driver.toda == session.toda,
      )
      .toList();

  List<Driver> visibleDrivers(AdminSession session) {
    final query = state.driverQuery.toLowerCase();
    return scopedDrivers(session).where((driver) {
      final matchesQuery =
          query.isEmpty ||
          '${driver.name} ${driver.plate} ${driver.enrollmentCode}'
              .toLowerCase()
              .contains(query);
      final matchesStatus =
          state.driverStatus == 'All statuses' ||
          (state.driverStatus == 'Needs review' &&
              (driver.status == DriverStatus.submitted ||
                  driver.status == DriverStatus.review)) ||
          driverStatusLabel(driver.status) == state.driverStatus;
      final matchesToda =
          state.driverToda == 'All TODAs' || driver.toda == state.driverToda;
      return matchesQuery && matchesStatus && matchesToda;
    }).toList();
  }

  List<Ride> visibleRides(AdminSession session) => state.rides
      .where(
        (ride) => session.role == AdminRole.lgu || ride.toda == session.toda,
      )
      .toList();

  List<SafetyReport> visibleReports(AdminSession session) => state.reports
      .where(
        (report) =>
            session.role == AdminRole.lgu || report.toda == session.toda,
      )
      .toList();

  List<Complaint> visibleComplaints(AdminSession session) => state.complaints
      .where(
        (complaint) =>
            session.role == AdminRole.lgu || complaint.toda == session.toda,
      )
      .toList();

  List<TripRating> visibleRatings(AdminSession session) => state.ratings
      .where(
        (rating) =>
            session.role == AdminRole.lgu || rating.toda == session.toda,
      )
      .toList();

  List<ReportedTripChat> visibleReportedChats(AdminSession session) =>
      session.role == AdminRole.lgu
      ? List.unmodifiable(state.reportedChats)
      : const [];

  /// LGU-only, same as visibleReportedChats -- commuters have no TODA
  /// affiliation, so there is no per-TODA scope for a discount claim to
  /// belong to. A TODA-scoped admin sees none, not an error.
  List<FareClassClaim> visibleFareClassClaims(AdminSession session) =>
      session.role == AdminRole.lgu
      ? List.unmodifiable(state.fareClassClaims)
      : const [];

  Future<void> refreshReportedChats(
    AdminSession session, {
    bool Function()? whileVisible,
  }) async {
    if (session.role != AdminRole.lgu) {
      throw StateError('Reported conversations are restricted to LGU review.');
    }
    final owner = _connectedSession;
    final request = ++_chatRequest;
    bool current() =>
        ref.mounted &&
        request == _chatRequest &&
        identical(owner, _connectedSession) &&
        owner?.role == AdminRole.lgu &&
        _isConnectedAs(session) &&
        (whileVisible?.call() ?? true);
    if (!current()) return;
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) throw StateError('Administrator session expired.');
    final index = await repository.loadReportedChatIndex(session);
    if (!current() || mapEquals(index, _chatIndex)) return;
    final changed = [
      for (final entry in index.entries)
        if (_chatIndex[entry.key] != entry.value) entry.key,
    ];
    final fetched = changed.isEmpty
        ? const <ReportedTripChat>[]
        : await repository.loadReportedChats(session, changed);
    final reports = {
      for (final r in state.reportedChats)
        if (!changed.contains(r.id)) r.id: r,
      for (final r in fetched) r.id: r,
    };
    if (current()) {
      // Leave out of the index any changed id that came back with no
      // readable row, so the next poll asks for it again instead of
      // treating it as already shown.
      final returned = {for (final r in fetched) r.id};
      _chatIndex = {
        for (final entry in index.entries)
          if (!changed.contains(entry.key) || returned.contains(entry.key))
            entry.key: entry.value,
      };
      state = state.copyWith(
        reportedChats: [for (final id in index.keys) ?reports[id]],
      );
    }
  }

  List<AuditEvent> visibleAudit(AdminSession session) => state.audit
      .where(
        (event) => session.role == AdminRole.lgu || event.toda == session.toda,
      )
      .toList();

  void setDriverQuery(String value) =>
      state = state.copyWith(driverQuery: value);
  void setDriverStatus(String value) =>
      state = state.copyWith(driverStatus: value);
  void setDriverToda(String value) => state = state.copyWith(driverToda: value);
  void selectRide(String? id) =>
      state = state.copyWith(selectedRide: id, clearSelectedRide: id == null);
  void setCompactDensity(bool value) =>
      state = state.copyWith(compactDensity: value);
  void setDesktopAlerts(bool value) =>
      state = state.copyWith(desktopAlerts: value);

  Future<void> updateOwnPassword({
    required AdminSession session,
    required String currentPassword,
    required String newPassword,
  }) async {
    final repository = ref.read(adminRepositoryProvider);
    final email = session.email;
    final userId = session.userId;
    if (!session.connected ||
        repository == null ||
        email == null ||
        userId == null) {
      throw StateError('Password changes require a connected account.');
    }
    await repository.updateOwnPassword(
      expectedUserId: userId,
      email: email,
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
  }

  /// Uploads a new profile photo and returns the freshly resolved session
  /// (new avatarUrl included) -- the caller sets auth.value from it, same
  /// pattern sign-in/session-restore already use, since AdminSession lives
  /// outside this controller's own AdminState.
  Future<AdminSession> changeProfilePhoto({
    required List<int> bytes,
    required String fileExtension,
  }) async {
    final repository = ref.read(adminRepositoryProvider);
    final session = _connectedSession;
    if (session == null || !session.connected || repository == null) {
      throw StateError('Photo changes require a connected account.');
    }
    final path = await repository.uploadProfilePhoto(
      bytes: bytes,
      fileExtension: fileExtension,
    );
    return repository.updateAvatarPath(path);
  }

  void resetViewFilters() => state = state.copyWith(
    driverQuery: '',
    driverStatus: 'All statuses',
    driverToda: 'All TODAs',
    clearSelectedRide: true,
  );

  Future<void> updateDriver(
    String id,
    DriverStatus status,
    String reason, {
    DateTime? until,
  }) async {
    final current = state.drivers.firstWhere((driver) => driver.id == id);
    final repository = _live('Updating a driver');
    final session = _connectedSession;
    if (session == null) throw StateError('Administrator session expired.');
    await repository.updateDriver(
      driver: current,
      status: status,
      reason: reason,
      session: session,
      until: until,
    );
    await _reloadAfterWrite();
  }

  /// For a commuter with several strikes. Drivers go through [updateDriver].
  Future<void> suspendAccount(
    String profileId, {
    required DateTime? until,
    required String reason,
  }) async {
    await _live(
      'Suspending an account',
    ).suspendAccount(profileId, until: until, reason: reason);
    await _reloadAfterWrite();
  }

  Future<void> updateDriverName({
    required String driverId,
    required String firstName,
    required String lastName,
    String? reason,
  }) async {
    final first = firstName.trim();
    final last = lastName.trim();
    if (first.isEmpty || last.isEmpty) {
      throw ArgumentError('First and last name are required.');
    }
    await _live('Renaming a driver').updateDriverName(
      driverId: driverId,
      firstName: first,
      lastName: last,
      reason: reason,
    );
    await _reloadAfterWrite();
  }

  Future<void> updateDriverRecord({
    required String driverId,
    required String firstName,
    required String lastName,
    required String plateNumber,
    required String bodyNumber,
    String? todaZoneId,
    DateTime? licenseExpiresOn,
    bool clearLicenseExpiry = false,
  }) async {
    final first = firstName.trim();
    final last = lastName.trim();
    if (first.isEmpty || last.isEmpty) {
      throw ArgumentError('First and last name are required.');
    }
    final current = state.drivers.firstWhere((driver) => driver.id == driverId);
    final zoneId = todaZoneId ?? current.todaZoneId;
    final repository = _live('Updating a driver record');
    if (zoneId == null) throw StateError('Choose an active TODA.');
    await repository.updateDriverRecord(
      driverId: driverId,
      firstName: first,
      lastName: last,
      plateNumber: plateNumber,
      bodyNumber: bodyNumber,
      todaZoneId: zoneId,
      licenseExpiresOn: clearLicenseExpiry ? null : licenseExpiresOn,
    );
    await _reloadAfterWrite();
  }

  /// The server, not the time we clicked, decides which administrator was first.
  Future<bool> acknowledgeNewReport(String id) async {
    final session = _connectedSession;
    if (session == null || session.role != AdminRole.lgu) {
      throw StateError('Only an LGU administrator can acknowledge a report.');
    }
    final pending = _pendingAcks[id];
    if (pending != null) return pending;
    Future<bool> send() async {
      final written = await _live(
        'Acknowledging a safety report',
      ).acknowledgeNewReport(id);
      if (!ref.mounted || !identical(session, _connectedSession)) {
        throw StateError('Administrator session changed.');
      }
      // Fetch current state: another administrator may have advanced the
      // report while the successful acknowledgment response was in flight.
      await _reloadAfterWrite();
      if (!ref.mounted || !identical(session, _connectedSession)) {
        throw StateError('Administrator session changed.');
      }
      return written;
    }

    final operation = _pendingAcks[id] = send();
    try {
      return await operation;
    } finally {
      if (identical(_pendingAcks[id], operation)) _pendingAcks.remove(id);
    }
  }

  Future<void> archiveRecord(String kind, String id, String reason) async {
    await _live('Archiving a record').archiveRecord(kind, id, reason);
    await _reloadAfterWrite();
  }

  Future<void> restoreRecord(ArchivedRecord record) async {
    await _live('Restoring a record').restoreRecord(record.kind, record.id);
    await _reloadAfterWrite();
  }

  Future<void> liftSuspension(String profileId) async {
    await _live('Lifting a suspension').liftSuspension(profileId);
    await _reloadAfterWrite();
  }

  Future<void> transitionReport(
    String id,
    ReportStatus status,
    String note, {
    String? expectedUpdatedAt,
  }) async {
    final repository = _live('Updating a safety report');
    final session = _connectedSession;
    if (session == null) throw StateError('Administrator session expired.');
    await _guardStale(
      () => repository.updateSafetyReport(
        reportId: id,
        status: status,
        note: note,
        session: session,
        expectedUpdatedAt: expectedUpdatedAt,
      ),
    );
    await _reloadAfterWrite();
  }

  Future<void> transitionComplaint(
    String id,
    ReportStatus status,
    String note, {
    String? expectedUpdatedAt,
  }) async {
    final repository = _live('Updating a complaint');
    await _guardStale(
      () => repository.updateComplaint(
        complaintId: id,
        status: status,
        note: note,
        expectedUpdatedAt: expectedUpdatedAt,
      ),
    );
    await _reloadAfterWrite();
  }

  /// The server refuses a change made from an out-of-date screen (another
  /// administrator changed the report first). Reload, then say so.
  Future<void> _guardStale(Future<void> Function() write) async {
    try {
      await write();
    } on PostgrestException catch (error) {
      if (error.code == '22023' &&
          error.message.startsWith('Another administrator changed')) {
        await _reloadAfterWrite();
        throw StaleReportException(error.message);
      }
      rethrow;
    }
  }

  /// A short-lived signed URL for a claim's submitted ID photo. Thin
  /// passthrough kept here rather than read directly off the repository
  /// provider, matching how every other screen action goes through this
  /// controller instead of the repository.
  Future<String> fareClassClaimPhotoUrl(String path) {
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) {
      // A rejected Future, not a synchronous throw: _ClaimPhoto calls this
      // from initState() and hands the result straight to a FutureBuilder,
      // which can only show an error state for a Future that actually
      // completes with one -- a synchronous throw here crashed the whole
      // console instead (caught by a widget test, not manually).
      return Future.error(
        StateError(
          'Viewing a claim photo requires the live Supabase connection.',
        ),
      );
    }
    return repository.fareClassClaimPhotoUrl(path);
  }

  Future<void> reviewFareClassClaim({
    required String claimId,
    required bool approve,
    String? rejectionReason,
  }) async {
    if (!state.connected) {
      throw StateError(
        'Discount claim review requires the live Supabase connection.',
      );
    }
    await ref
        .read(adminRepositoryProvider)!
        .reviewFareClassClaim(
          claimId: claimId,
          approve: approve,
          rejectionReason: rejectionReason,
        );
    await _reloadAfterWrite();
  }

  /// Removes a rejected claim and its ID photo for good. The server refuses
  /// a claim that is pending or approved.
  Future<void> deleteFareClassClaim(FareClassClaim claim) async {
    if (!state.connected) {
      throw StateError(
        'Deleting a discount claim requires the live Supabase connection.',
      );
    }
    await ref
        .read(adminRepositoryProvider)!
        .deleteFareClassClaim(
          claimId: claim.id,
          idPhotoPath: claim.idPhotoPath,
        );
    await _reloadAfterWrite();
  }

  /// A short-lived signed URL for a driver's uploaded document. Same
  /// rejected-Future-not-a-throw shape as fareClassClaimPhotoUrl above, and
  /// for the same reason.
  Future<String> driverDocumentPhotoUrl(String path, {bool download = false}) {
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) {
      return Future.error(
        StateError(
          'Viewing a driver document requires the live Supabase connection.',
        ),
      );
    }
    return repository.driverDocumentPhotoUrl(path, download: download);
  }

  Future<({String id, String path})> uploadDriverDocument({
    required String driverId,
    required String documentType,
    required Uint8List bytes,
    required String fileExtension,
    required String contentType,
  }) async {
    if (!state.connected) {
      throw StateError(
        'Uploading a driver document requires the live Supabase connection.',
      );
    }
    final saved = await ref
        .read(adminRepositoryProvider)!
        .uploadDriverDocument(
          driverId: driverId,
          documentType: documentType,
          bytes: bytes,
          fileExtension: fileExtension,
          contentType: contentType,
        );
    await _reloadAfterWrite();
    return saved;
  }

  Future<void> setDocumentExpiry({
    required String documentId,
    required String storagePath,
    required DateTime expiresOn,
  }) async {
    await _live('Saving an expiry date').setDocumentExpiry(
      documentId: documentId,
      storagePath: storagePath,
      expiresOn: expiresOn,
    );
    await _reloadAfterWrite();
  }

  Future<void> reviewDriverDocument({
    required String documentId,
    required String storagePath,
    required bool approve,
    String? rejectionReason,
  }) async {
    if (!state.connected) {
      throw StateError(
        'Driver document review requires the live Supabase connection.',
      );
    }
    await ref
        .read(adminRepositoryProvider)!
        .reviewDriverDocument(
          documentId: documentId,
          storagePath: storagePath,
          approve: approve,
          rejectionReason: rejectionReason,
        );
    await _reloadAfterWrite();
  }

  /// LGU-only. Loaded on demand by AdminsScreen, not part of the main
  /// refresh() snapshot -- same reasoning refreshReportedChats already
  /// establishes for its own LGU-only, low-frequency data.
  Future<void> refreshAdminAccounts(AdminSession session) async {
    if (session.role != AdminRole.lgu) {
      throw StateError(
        'Administrator accounts are managed by an LGU administrator.',
      );
    }
    if (!_isConnectedAs(session)) return;
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) throw StateError('Administrator session expired.');
    final snapshot = await repository.loadAdminAccounts();
    if (_isConnectedAs(session)) {
      state = state.copyWith(
        adminAccounts: snapshot.accounts,
        adminInvites: snapshot.invites,
        todaZoneOptions: snapshot.todaZoneOptions,
      );
    }
  }

  Future<void> sendAdminInvite({
    required String email,
    required String scope,
    String? todaZoneId,
  }) async {
    if (!state.connected) {
      throw StateError(
        'Sending an admin invite requires the live Supabase connection.',
      );
    }
    await ref
        .read(adminRepositoryProvider)!
        .sendAdminInvite(email: email, scope: scope, todaZoneId: todaZoneId);
    final session = _connectedSession;
    if (session != null) await refreshAdminAccounts(session);
  }

  Future<void> revokeAdminInvite(String inviteId) async {
    if (!state.connected) {
      throw StateError(
        'Revoking an admin invite requires the live Supabase connection.',
      );
    }
    await ref.read(adminRepositoryProvider)!.revokeAdminInvite(inviteId);
    final session = _connectedSession;
    if (session != null) await refreshAdminAccounts(session);
  }

  Future<void> removeAdmin(String adminId) async {
    if (!state.connected) {
      throw StateError(
        'Removing an administrator requires the live Supabase connection.',
      );
    }
    await ref.read(adminRepositoryProvider)!.removeAdmin(adminId);
    final session = _connectedSession;
    if (session != null) await refreshAdminAccounts(session);
  }

  /// Thin pass-throughs for the public accept-invite screen, which runs
  /// before any admin session exists -- no state to refresh, same
  /// rejected-Future-not-a-throw shape as driverDocumentPhotoUrl above.
  Future<String> lookupAdminInvite(String token) {
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) {
      return Future.error(
        StateError('This invite page requires the live Supabase connection.'),
      );
    }
    return repository.lookupAdminInvite(token);
  }

  Future<void> acceptAdminInvite({
    required String token,
    required String firstName,
    required String lastName,
    required String password,
  }) {
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) {
      return Future.error(
        StateError('This invite page requires the live Supabase connection.'),
      );
    }
    return repository.acceptAdminInvite(
      token: token,
      firstName: firstName,
      lastName: lastName,
      password: password,
    );
  }

  /// Existing-account candidates for an email, for the enroll-driver
  /// dialog's first step.
  Future<List<DriverCandidate>> previewDriverCandidate(String email) async {
    if (!state.connected) {
      throw StateError(
        'Looking up an existing account requires the live Supabase connection.',
      );
    }
    return ref.read(adminRepositoryProvider)!.previewDriverCandidate(email);
  }

  Future<void> promoteCommuterToDriver({
    required String email,
    required String confirmValue,
    required String todaZoneId,
    String? bodyNumber,
    String? reason,
  }) async {
    if (!state.connected) {
      throw StateError(
        'Promoting a driver requires the live Supabase connection.',
      );
    }
    await ref
        .read(adminRepositoryProvider)!
        .promoteCommuterToDriver(
          email: email,
          confirmValue: confirmValue,
          todaZoneId: todaZoneId,
          bodyNumber: bodyNumber,
          reason: reason,
        );
    await _reloadAfterWrite();
  }

  Future<void> sendDriverInvite({
    required String email,
    required String todaZoneId,
    String? bodyNumber,
  }) async {
    if (!state.connected) {
      throw StateError(
        'Sending a driver invite requires the live Supabase connection.',
      );
    }
    await ref
        .read(adminRepositoryProvider)!
        .sendDriverInvite(
          email: email,
          todaZoneId: todaZoneId,
          bodyNumber: bodyNumber,
        );
    final session = _connectedSession;
    if (session != null) await refreshDriverInvites();
  }

  Future<void> revokeDriverInvite(String inviteId) async {
    if (!state.connected) {
      throw StateError(
        'Revoking a driver invite requires the live Supabase connection.',
      );
    }
    await ref.read(adminRepositoryProvider)!.revokeDriverInvite(inviteId);
    await refreshDriverInvites();
  }

  /// LGU-only, loaded on demand by DriversScreen -- not part of the main
  /// refresh() snapshot, same reasoning refreshAdminAccounts
  /// establishes for its own LGU-only, low-frequency data.
  Future<void> refreshDriverInvites() async {
    final owner = _connectedSession;
    if (!state.connected || owner?.role != AdminRole.lgu) return;
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) throw StateError('Administrator session expired.');
    final result = await repository.loadDriverInvites();
    if (!ref.mounted || !identical(owner, _connectedSession)) return;
    state = state.copyWith(
      driverInvites: result.invites,
      todaZoneOptions: result.zones,
    );
  }

  /// Thin pass-throughs for the public accept-driver-invite screen, which
  /// runs before any admin session exists -- no state to refresh, same
  /// rejected-Future-not-a-throw shape lookupAdminInvite uses.
  Future<({String email, String todaZoneName})> lookupDriverInvite(
    String token,
  ) {
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) {
      return Future.error(
        StateError('This invite page requires the live Supabase connection.'),
      );
    }
    return repository.lookupDriverInvite(token);
  }

  Future<void> acceptDriverInvite({
    required String token,
    required String displayName,
    required String mobileNumber,
    required String password,
  }) {
    final repository = ref.read(adminRepositoryProvider);
    if (repository == null) {
      return Future.error(
        StateError('This invite page requires the live Supabase connection.'),
      );
    }
    return repository.acceptDriverInvite(
      token: token,
      displayName: displayName,
      mobileNumber: mobileNumber,
      password: password,
    );
  }
}

class _SafetySweep {
  Object? active;
  bool pending = false;

  void clear() {
    active = null;
    pending = false;
  }
}

/// Before sign-in and after sign-out there are no records at all -- the
/// console only ever shows live Supabase data.
const emptyAdminState = AdminState(
  drivers: [],
  reports: [],
  rides: [],
  boundaries: [],
  audit: [],
);
