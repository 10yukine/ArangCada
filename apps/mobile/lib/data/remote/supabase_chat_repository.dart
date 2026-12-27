import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/chat.dart';
import '../../domain/models/trip_chat_group.dart';
import '../repositories/chat_repository.dart';
import 'supabase_ride_repository.dart';
import 'supabase_voice_notes.dart';

/// Participant-only trip chat, retained read-only for 30 days after a ride.
class SupabaseChatRepository extends ChangeNotifier implements ChatRepository {
  SupabaseChatRepository(this._client, this._rides) {
    _rides.addListener(_synchronizeTrips);
    _synchronizeTrips();
    unawaited(_loadRecentTrips());
  }

  static const _uuid = Uuid();

  final SupabaseClient _client;
  late final voiceNotes = SupabaseVoiceNotes(_client);
  final SupabaseRideRepository _rides;
  final StreamController<List<ChatThread>> _changes =
      StreamController<List<ChatThread>>.broadcast();
  final Map<String, _LiveChat> _live = {};
  // A token represents an in-flight or successful history load. Re-entry,
  // reactivation and logout invalidate the token even if the ID is reused.
  final Map<String, Object> _history = {};
  Timer? _historyRetry;
  final Map<String, List<ChatMessage>> _messages = {};
  final Map<String, int> _unread = {};
  final Set<String> _initializedTrips = {};
  List<ChatThread> _threads = const [];
  List<TripChatGroup> _groups = [];
  Timer? _expiryTimer;
  bool _disposed = false;

  /// The server's 30-day read of this user's trips, by id. A live row for
  /// the same trip replaces its entry as it arrives, so the entry is never
  /// older than the last live row. It keeps a conversation listed for its
  /// 30 days after the live list has moved past its trip.
  final Map<String, Map<String, dynamic>> _recentTrips = {};

  Future<void> _loadRecentTrips() async {
    List<Map<String, dynamic>> rows;
    try {
      rows = await _rides.loadRecentTrips();
    } catch (_) {
      // The live list still shows its own trips' conversations.
      return;
    }
    if (_disposed) return;
    final live = {for (final row in _rides.trips) row['id']};
    for (final row in rows) {
      final id = row['id'];
      if (id is String && !live.contains(id)) _recentTrips[id] = row;
    }
    _synchronizeTrips();
  }

  List<Map<String, dynamic>> _mergedTrips() {
    final live = _rides.trips;
    if (_recentTrips.isEmpty) return live;
    final ids = <Object?>{};
    for (final row in live) {
      final id = row['id'];
      ids.add(id);
      if (id is String && _recentTrips.containsKey(id)) _recentTrips[id] = row;
    }
    return [
      ...live,
      for (final row in _recentTrips.values)
        if (!ids.contains(row['id'])) row,
    ]..sort(
      (a, b) => (b['requested_at'] as String? ?? '').compareTo(
        a['requested_at'] as String? ?? '',
      ),
    );
  }

  String get _userId => _client.auth.currentUser!.id;

  void _synchronizeTrips() {
    if (_disposed) return;
    _groups = TripChatGroup.retained(_mergedTrips());
    final visible = _groups.expand((group) => group.trips).toList();
    _expiryTimer?.cancel();
    DateTime? nextExpiry;
    for (final trip in visible) {
      if (trip['status'] != 'completed') continue;
      final expiry = DateTime.parse(
        trip['completed_at'] as String,
      ).add(const Duration(days: 30, milliseconds: 1));
      if (nextExpiry == null || expiry.isBefore(nextExpiry)) {
        nextExpiry = expiry;
      }
    }
    if (nextExpiry != null) {
      final delay = nextExpiry.difference(DateTime.now());
      _expiryTimer = Timer(
        delay.isNegative ? Duration.zero : delay,
        _synchronizeTrips,
      );
    }

    final visibleIds = visible.map((trip) => trip['id'] as String).toSet();
    final activeIds = {
      for (final trip in visible)
        if (TripChatGroup.activeStatuses.contains(trip['status']))
          trip['id'] as String,
    };
    for (final id
        in _live.keys.where((id) => !activeIds.contains(id)).toList()) {
      _live.remove(id)!.stop();
    }
    _history.removeWhere(
      (id, _) => !visibleIds.contains(id) || activeIds.contains(id),
    );
    _messages.removeWhere((id, _) => !visibleIds.contains(id));
    _unread.removeWhere((id, _) => !visibleIds.contains(id));
    _initializedTrips.removeWhere((id) => !visibleIds.contains(id));

    final token = Object();
    final pending = <Map<String, dynamic>>[];
    for (final trip in visible) {
      final id = trip['id'] as String;
      if (activeIds.contains(id)) {
        final live = _live.putIfAbsent(id, _LiveChat.new);
        if (live.subscription == null) _listen(trip, live);
        if (!live.avatarStarted) {
          live.avatarStarted = true;
          unawaited(_loadCounterpartAvatar(id, live));
        }
      } else if (!_history.containsKey(id)) {
        _history[id] = token;
        pending.add(trip);
      }
    }
    if (pending.isNotEmpty) unawaited(_loadHistory(pending, token));
    _rebuildThreads();
  }

  void _listen(Map<String, dynamic> trip, _LiveChat live) {
    final id = trip['id'] as String;
    live.reconnect?.cancel();
    live.subscription = _client
        .from('trip_messages')
        .stream(primaryKey: ['id'])
        .eq('trip_id', id)
        .order('created_at', ascending: true)
        .listen(
          (rows) {
            if (_live[id] == live) _receiveMessages(trip, rows);
          },
          onError: (_) {
            // The SDK refreshes its snapshot on reconnect; keep the cache.
          },
          onDone: () {
            if (_live[id] != live) return;
            live.subscription = null;
            live.reconnect = Timer(
              const Duration(seconds: 30),
              _synchronizeTrips,
            );
          },
        );
  }

  Future<void> _loadHistory(
    List<Map<String, dynamic>> trips,
    Object token,
  ) async {
    const batchSize = 50; // Bound the URL as well as the number of queries.
    const pageSize = 200;
    for (var i = 0; i < trips.length; i += batchSize) {
      final batch = trips
          .skip(i)
          .take(batchSize)
          .where((trip) => _history[trip['id']] == token)
          .toList();
      if (batch.isEmpty) continue;
      final byId = {
        for (final trip in batch)
          trip['id'] as String: <Map<String, dynamic>>[],
      };
      try {
        for (var offset = 0; ; offset += pageSize) {
          if (!byId.keys.any((id) => _history[id] == token)) break;
          final rows = await _client
              .from('trip_messages')
              .select()
              .inFilter('trip_id', byId.keys.toList())
              .order('created_at', ascending: true)
              .order('id', ascending: true)
              .range(offset, offset + pageSize - 1);
          for (final row in rows) {
            byId[row['trip_id']]?.add(row);
          }
          if (rows.length < pageSize) break;
        }
        var changed = false;
        for (final trip in batch) {
          final id = trip['id'] as String;
          if (_history[id] != token) continue;
          _receiveMessages(trip, byId[id]!, notify: false);
          changed = true;
        }
        if (changed) _rebuildThreads();
      } on Exception {
        // Retain the last complete snapshot on partial pages / network errors.
        // Retry on the next ride update, or on a timer if no ride changes.
        for (final id in byId.keys) {
          if (_history[id] != token) continue;
          _history.remove(id);
          _historyRetry ??= Timer(const Duration(minutes: 1), () {
            _historyRetry = null;
            _synchronizeTrips();
          });
        }
      }
    }
  }

  ChatThread _threadFromGroup(TripChatGroup group) {
    final trip = group.current;
    final id = trip['id'] as String;
    final messages =
        group.tripIds.expand((id) => _messages[id] ?? <ChatMessage>[]).toList()
          ..sort((a, b) => a.sentAt.compareTo(b.sentAt));
    return ChatThread(
      id: group.id,
      tripId: id,
      commuterName: trip['rider_display_name'] as String? ?? 'Commuter',
      driverName: trip['driver_display_name'] as String? ?? 'Driver',
      bodyNumber: trip['driver_body_number'] as String? ?? 'Verified driver',
      todaName: trip['toda_name'] as String? ?? 'Assigned TODA',
      messages: List.unmodifiable(messages),
      unreadCount: group.tripIds.fold(0, (sum, id) => sum + (_unread[id] ?? 0)),
      isActiveTrip: group.active,
      counterpartAvatarUrl: _live[id]?.avatarUrl,
    );
  }

  Future<void> _loadCounterpartAvatar(String id, _LiveChat live) async {
    var refresh = const Duration(minutes: 55);
    try {
      final path = await _client.rpc<String?>(
        'trip_counterpart_avatar_path',
        params: {'p_trip_id': id},
      );
      if (_live[id] != live) return;
      final url = path == null
          ? null
          : await _client.storage
                .from('profile-photos')
                .createSignedUrl(path, 3600);
      if (_live[id] != live) return;
      live.avatarUrl = url;
      _rebuildThreads();
    } catch (_) {
      // Cosmetic, including malformed responses: never interrupt the chat.
      refresh = const Duration(minutes: 1);
    } finally {
      if (_live[id] == live) {
        live.avatarRefresh = Timer(
          refresh,
          () => _loadCounterpartAvatar(id, live),
        );
      }
    }
  }

  void _receiveMessages(
    Map<String, dynamic> trip,
    List<Map<String, dynamic>> rows, {
    bool notify = true,
  }) {
    final tripId = trip['id'] as String;
    final previous = _messages[tripId] ?? const <ChatMessage>[];
    final priorIds = previous
        .where((message) => message.remoteId != null)
        .map((message) => message.remoteId)
        .toSet();
    final remote = rows
        .map((row) {
          final sender = row['sender_id'] as String;
          final id = row['id'] as String;
          return ChatMessage(
            id: id,
            remoteId: id,
            threadId: tripId,
            author: sender == trip['driver_id']
                ? ChatMessageAuthor.driver
                : ChatMessageAuthor.commuter,
            body: row['body'] as String,
            sentAt: DateTime.parse(row['created_at'] as String).toLocal(),
            voicePath: row['voice_path'] as String?,
            voiceDurationMs: row['voice_duration_ms'] as int?,
          );
        })
        .toList(growable: false);

    if (_initializedTrips.contains(tripId)) {
      final newIncoming = rows.where((row) {
        return row['sender_id'] != _userId && !priorIds.contains(row['id']);
      }).length;
      _unread[tripId] = (_unread[tripId] ?? 0) + newIncoming;
    }
    _initializedTrips.add(tripId);
    final optimistic = previous.where((message) {
      return message.remoteId == null &&
          message.status != ChatMessageStatus.sent;
    });
    _messages[tripId] = [...remote, ...optimistic];
    if (notify) _rebuildThreads();
  }

  void _rebuildThreads() {
    _threads = _groups.map(_threadFromGroup).toList(growable: false);
    _emit();
  }

  void _emit() {
    if (_disposed) return;
    _changes.add(List.unmodifiable(_threads));
    notifyListeners();
  }

  @override
  Stream<List<ChatThread>> watchThreads() async* {
    yield List.unmodifiable(_threads);
    yield* _changes.stream;
  }

  @override
  List<ChatThread> get threads => List.unmodifiable(_threads);

  String? get activeThreadId {
    for (final thread in _threads) {
      if (thread.isActiveTrip) return thread.id;
    }
    return null;
  }

  String _resolveId(String id) => id == 'thread-active'
      ? (activeThreadId ?? (_rides.activeTrip?['id'] as String?) ?? id)
      : id;

  @override
  ChatThread? threadById(String id) {
    final resolved = _resolveId(id);
    for (var i = 0; i < _groups.length; i++) {
      if (_groups[i].id == resolved || _groups[i].tripIds.contains(resolved)) {
        return _threads[i];
      }
    }
    return null;
  }

  @override
  int get totalUnread => _threads.fold(0, (count, thread) {
    return count + thread.unreadCount;
  });

  @override
  ChatThread ensureActiveTripThread({
    required String commuterName,
    required String driverName,
    required String bodyNumber,
    required String todaName,
  }) {
    _synchronizeTrips();
    final thread = threadById('thread-active');
    if (thread == null) {
      throw StateError('Chat opens after the driver accepts the ride.');
    }
    return thread;
  }

  @override
  void closeActiveTripThread() => _synchronizeTrips();

  @override
  Future<ChatMessage> sendMessage({
    required String threadId,
    required String body,
    required ChatMessageAuthor author,
  }) async {
    final thread = threadById(threadId);
    if (thread == null) throw StateError('Conversation not found.');
    if (thread.isReadOnly) throw StateError('This conversation is closed.');
    final resolved = thread.tripId!;
    final trimmed = body.trim();
    if (trimmed.isEmpty || trimmed.length > 1000) {
      throw StateError('Messages must contain 1 to 1,000 characters.');
    }

    final pending = ChatMessage(
      id: 'pending-${_uuid.v4()}',
      threadId: resolved,
      author: author,
      body: trimmed,
      sentAt: DateTime.now(),
      status: ChatMessageStatus.sending,
    );
    _messages[resolved] = [...?_messages[resolved], pending];
    _rebuildThreads();

    try {
      final result = await _client.rpc(
        'send_trip_message',
        params: {'p_trip_id': resolved, 'p_body': trimmed},
      );
      final row = result is List
          ? Map<String, dynamic>.from(result.first as Map)
          : Map<String, dynamic>.from(result as Map);
      final remoteId = row['id'] as String;
      final acknowledged = ChatMessage(
        id: remoteId,
        remoteId: remoteId,
        threadId: resolved,
        author: author,
        body: trimmed,
        sentAt: DateTime.parse(row['created_at'] as String).toLocal(),
      );
      _messages[resolved] = (_messages[resolved] ?? [])
          .where((message) {
            return message.id != pending.id && message.remoteId != remoteId;
          })
          .followedBy([acknowledged])
          .toList();
      _rebuildThreads();
      return acknowledged;
    } on Exception {
      _setMessageStatus(resolved, pending.id, ChatMessageStatus.failed);
      throw StateError('Message could not be sent. Tap Retry.');
    }
  }

  void _setMessageStatus(
    String threadId,
    String messageId,
    ChatMessageStatus status,
  ) {
    _messages[threadId] = (_messages[threadId] ?? []).map((message) {
      return message.id == messageId
          ? message.copyWith(status: status)
          : message;
    }).toList();
    _rebuildThreads();
  }

  Future<void> sendVoice({
    required String tripId,
    required String messageId,
    required Uint8List bytes,
    required int durationMs,
  }) async {
    final trip = _rides.trips.where((trip) => trip['id'] == tripId).firstOrNull;
    if (_disposed || trip == null) {
      throw StateError('Conversation unavailable.');
    }
    final row = await voiceNotes.send(
      tripId: tripId,
      messageId: messageId,
      bytes: bytes,
      durationMs: durationMs,
    );
    if (_disposed) return;
    final message = ChatMessage(
      id: row['id'] as String,
      remoteId: row['id'] as String,
      threadId: tripId,
      author: row['sender_id'] == trip['driver_id']
          ? ChatMessageAuthor.driver
          : ChatMessageAuthor.commuter,
      body: row['body'] as String,
      sentAt: DateTime.parse(row['created_at'] as String).toLocal(),
      voicePath: row['voice_path'] as String?,
      voiceDurationMs: row['voice_duration_ms'] as int?,
    );
    _messages[tripId] = [
      ...?_messages[tripId]?.where((existing) => existing.id != message.id),
      message,
    ];
    _rebuildThreads();
  }

  @override
  Future<void> retryMessage({
    required String threadId,
    required String messageId,
  }) async {
    final thread = threadById(threadId);
    if (thread == null || thread.isReadOnly) {
      throw StateError('This conversation is closed.');
    }
    final failed = thread.messages.firstWhere(
      (message) => message.id == messageId,
    );
    // Never silently resend a message from an earlier ride into a new ride.
    if (failed.threadId != thread.tripId ||
        failed.status != ChatMessageStatus.failed) {
      throw StateError(
        'Only failed messages from the current ride can be retried.',
      );
    }
    final resolved = failed.threadId;
    _messages[resolved] = (_messages[resolved] ?? [])
        .where((message) => message.id != messageId)
        .toList();
    await sendMessage(
      threadId: resolved,
      body: failed.body,
      author: failed.author,
    );
  }

  @override
  Future<void> markRead(String threadId) async {
    final thread = threadById(threadId);
    if (thread == null) return;
    final group = _groups.firstWhere((group) => group.id == thread.id);
    for (final id in group.tripIds) {
      _unread[id] = 0;
    }
    _rebuildThreads();
  }

  @override
  Future<void> markUnread(String threadId) async {
    final thread = threadById(threadId);
    if (thread == null || thread.unreadCount != 0) return;
    final resolved = thread.tripId!;
    _unread[resolved] = 1;
    _rebuildThreads();
  }

  @override
  void clearSession() {
    _recentTrips.clear();
    _expiryTimer?.cancel();
    _historyRetry?.cancel();
    _historyRetry = null;
    for (final live in _live.values) {
      live.stop();
    }
    _live.clear();
    _history.clear();
    _messages.clear();
    _unread.clear();
    _groups.clear();
    _initializedTrips.clear();
    _threads = const [];
    _emit();
  }

  @override
  void dispose() {
    _rides.removeListener(_synchronizeTrips);
    clearSession();
    _disposed = true;
    unawaited(_changes.close());
    super.dispose();
  }
}

class _LiveChat {
  StreamSubscription<List<Map<String, dynamic>>>? subscription;
  Timer? reconnect;
  Timer? avatarRefresh;
  bool avatarStarted = false;
  String? avatarUrl;

  void stop() {
    reconnect?.cancel();
    avatarRefresh?.cancel();
    unawaited(subscription?.cancel());
  }
}
