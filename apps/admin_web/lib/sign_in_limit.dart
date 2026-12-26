import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Five failed sign-ins in this browser, then a wait.
///
/// Kept in the browser on purpose: locking the account itself would let a
/// stranger lock an administrator out. Requests made without this page still
/// meet the security check and the sign-in service's own limits.
class SignInLimit {
  SignInLimit({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;

  static const tries = 5;
  static const wait = Duration(minutes: 15);
  static const _key = 'admin-sign-in-failures';

  int _count = 0;
  DateTime? _last;

  void load(SharedPreferences preferences) {
    final parts = preferences.getString(_key)?.split('|') ?? const [];
    if (parts.length != 2) return;
    _count = int.tryParse(parts[0]) ?? 0;
    _last = DateTime.tryParse(parts[1]);
  }

  /// Minutes until the next try, rounded up. Null when one is allowed now.
  int? get minutesLeft {
    final last = _last;
    if (last == null || _count < tries) return null;
    final left = last.add(wait).difference(_now());
    return left <= Duration.zero ? null : (left.inSeconds / 60).ceil();
  }

  /// Counts one failure and answers how many tries are left.
  int recordFailure() {
    final last = _last;
    final now = _now();
    if (last == null || !now.isBefore(last.add(wait))) _count = 0;
    _count++;
    _last = now;
    unawaited(_save());
    return _count >= tries ? 0 : tries - _count;
  }

  void clear() {
    _count = 0;
    _last = null;
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      // Read after the wait, so that two saves can land in either order.
      final last = _last;
      last == null
          ? await preferences.remove(_key)
          : await preferences.setString(
              _key,
              '$_count|${last.toIso8601String()}',
            );
    } catch (_) {
      // A browser that refuses storage still counts until the page reloads.
    }
  }
}

final signInLimit = SignInLimit();
