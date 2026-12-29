/// A server-stamped end, never inferred from a local transition or updated_at.
class EndedTrip {
  const EndedTrip._(this.id, this.endedAt, this.completed);

  final String id;
  final DateTime endedAt;
  final bool completed;
  DateTime get deadline => endedAt.add(const Duration(minutes: 10));

  bool isOpen(DateTime? now) =>
      now != null && !now.isBefore(endedAt) && now.isBefore(deadline);

  static EndedTrip? fromRow(Map<String, dynamic> row) {
    if (row case {
      'id': final String id,
      'status': final String status,
      'ended_at': final String stamp,
      'driver_id': final String driver,
      'rider_id': final String rider,
    }) {
      if (id.isEmpty || driver.isEmpty || rider.isEmpty) return null;
      if (status != 'completed' &&
          status != 'cancelled_by_rider' &&
          status != 'cancelled_by_driver') {
        return null;
      }
      final end = DateTime.tryParse(stamp);
      if (end == null || !end.isUtc) return null;
      return EndedTrip._(id, end, status == 'completed');
    }
    return null;
  }
}
