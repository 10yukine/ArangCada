import 'package:hive/hive.dart';

/// Five wrong passwords on this phone, then a wait.
///
/// It is kept on the phone on purpose. Supabase offers a server-side limit per
/// account only on its Team plan, and a lock on the account would let a
/// stranger lock somebody else out. Requests that go around the app still meet
/// the security check and Supabase's own limits.
class SignInAttempts {
  SignInAttempts(this._box, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Box<String>? _box;
  final DateTime Function() _now;

  static const limit = 5;
  static const wait = Duration(minutes: 15);
  static const _key = 'sign_in_attempts';

  /// Wrong tries so far and when the last one was. Forgotten after [wait].
  (int, DateTime?) get _state {
    final parts = _box?.get(_key)?.split('|');
    final at = parts == null || parts.length != 2
        ? null
        : DateTime.tryParse(parts[1]);
    if (at == null || !_now().isBefore(at.add(wait))) return (0, null);
    return (int.tryParse(parts![0]) ?? 0, at);
  }

  /// How long until another try is allowed, or null when one is.
  Duration? get waitLeft {
    final (count, at) = _state;
    return count < limit || at == null ? null : at.add(wait).difference(_now());
  }

  /// Counts one wrong password and answers how many tries are left.
  int recordFailure() {
    final count = _state.$1 + 1;
    _box?.put(_key, '$count|${_now().toIso8601String()}');
    return count >= limit ? 0 : limit - count;
  }

  void clear() => _box?.delete(_key);
}
