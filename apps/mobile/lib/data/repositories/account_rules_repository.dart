import 'package:supabase_flutter/supabase_flutter.dart';

/// A report someone filed about the signed-in person: what kind and which
/// trip, never the words of whoever filed it.
class ReportAboutMe {
  const ReportAboutMe({
    required this.id,
    required this.tripAt,
    required this.category,
    required this.closed,
    this.myAnswer,
    this.pausedUntil,
  });

  factory ReportAboutMe.fromRow(Map<String, dynamic> row) => ReportAboutMe(
    id: row['id'] as String,
    tripAt: DateTime.parse(row['trip_at'] as String).toLocal(),
    category: row['category'] as String,
    closed: row['status'] == 'resolved' || row['status'] == 'dismissed',
    myAnswer: row['my_statement'] as String?,
    pausedUntil: DateTime.tryParse(
      row['paused_until'] as String? ?? '',
    )?.toLocal(),
  );

  final String id;
  final DateTime tripAt;
  final String category;
  final bool closed;
  final String? myAnswer;

  /// Set while this report is what keeps the person from booking.
  final DateTime? pausedUntil;
}

typedef BlockedPerson = ({String id, String name});
typedef AverageRating = ({double? average, int total});

/// Reports about the signed-in person and the people they chose not to ride
/// with. Every rule behind these is enforced on the server.
abstract class AccountRulesRepository {
  Future<List<ReportAboutMe>> reportsAboutMe();

  /// Gives the person's side once.
  Future<void> answer(String reportId, String statement);
  Future<List<BlockedPerson>> blockedPeople();
  Future<void> unblock(String personId);

  /// The caller's own, or that of the other person on [tripId] while the trip
  /// is live. Null when there is nothing to show.
  Future<AverageRating?> averageRating(String? tripId);
}

class SupabaseAccountRulesRepository implements AccountRulesRepository {
  SupabaseAccountRulesRepository(this._client);
  final SupabaseClient _client;
  static const _timeout = Duration(seconds: 15);

  @override
  Future<AverageRating?> averageRating(String? tripId) async {
    final rows =
        await _client
                .rpc('average_rating', params: {'p_trip_id': tripId})
                .timeout(_timeout)
            as List;
    if (rows.isEmpty) return null;
    final row = rows.first as Map<String, dynamic>;
    return (
      average: (row['average'] as num?)?.toDouble(),
      total: (row['total'] as num).toInt(),
    );
  }

  @override
  Future<List<ReportAboutMe>> reportsAboutMe() async => [
    for (final row
        in await _client.rpc('reports_about_me').timeout(_timeout) as List)
      ReportAboutMe.fromRow(row as Map<String, dynamic>),
  ];

  @override
  Future<void> answer(String reportId, String statement) => _client
      .rpc(
        'answer_report',
        params: {'p_complaint_id': reportId, 'p_statement': statement},
      )
      .timeout(_timeout);

  @override
  Future<List<BlockedPerson>> blockedPeople() async => [
    for (final row
        in await _client
            .from('personal_blocks')
            .select('blocked_id, blocked_name')
            .order('created_at')
            .timeout(_timeout))
      (id: row['blocked_id'] as String, name: row['blocked_name'] as String),
  ];

  @override
  Future<void> unblock(String personId) async {
    final removed = await _client
        .from('personal_blocks')
        .delete()
        .eq('blocked_id', personId)
        .select('blocked_id')
        .timeout(_timeout);
    if (removed.length != 1 || removed.single['blocked_id'] != personId) {
      throw StateError('Block removal was not confirmed.');
    }
  }
}
