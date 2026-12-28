import 'dart:async';

import 'package:arangcada/data/remote/android_trip_tracking.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ph.calamba.arangcada/trip_location');
  final messenger = binding.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final starts = <Completer<bool>>[];

  setUp(() {
    calls.clear();
    starts.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'start') {
        final reply = Completer<bool>();
        starts.add(reply);
        return reply.future;
      }
      return true;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  AndroidTripTracking active() => AndroidTripTracking()
    ..didChangeAppLifecycleState(AppLifecycleState.resumed)
    ..sync('ride');
  Future<void> settle() => Future<void>.delayed(Duration.zero);
  Future<void> stopped(Object? id) => messenger.handlePlatformMessage(
    channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall('stopped', id)),
    (_) {},
  );

  test(
    'hidden fixes wait for Android to confirm a foreground notification',
    () async {
      final t = active();
      addTearDown(t.dispose);
      await settle();
      t.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(t.canSample, isFalse);
      var notices = 0;
      t.addListener(() => notices++);
      starts.single.complete(true);
      await settle();
      expect(t.canSample, isTrue);
      expect(notices, 1, reason: 'the single GPS loop can restart now');
    },
  );

  test(
    'a late start reply cannot grant the next trip a background lease',
    () async {
      final t = active();
      addTearDown(t.dispose);
      await settle();
      t.sync('new ride');
      await settle();
      t.didChangeAppLifecycleState(AppLifecycleState.detached);
      starts.first.complete(true);
      await settle();
      expect(t.canSample, isFalse);
      starts.last.complete(false);
      await settle();
      expect(t.canSample, isFalse);
      expect(t.foregroundOnly, isTrue);
    },
  );

  test(
    'after the server rejects the trip, resume alone cannot restart background GPS',
    () async {
      final t = active();
      addTearDown(t.dispose);
      await settle();
      starts.single.complete(true);
      await settle();
      t.rejected('ride');
      t.didChangeAppLifecycleState(AppLifecycleState.paused);
      t.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle();
      expect(starts, hasLength(1));
      t.accepted('another ride');
      await settle();
      expect(starts, hasLength(1));
      t.accepted('ride'); // A new foreground write revalidated this ride.
      await settle();
      expect(starts, hasLength(2));
      starts.last.complete(true);
      await settle();
    },
  );

  test('resuming after native expiry needs a fresh accepted write', () async {
    final t = active();
    addTearDown(t.dispose);
    await settle();
    starts.single.complete(true);
    await settle();
    t.didChangeAppLifecycleState(AppLifecycleState.paused);
    await stopped(calls.first.arguments);
    expect(t.canSample, isFalse);
    t.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(starts, hasLength(1));
    t.accepted('ride');
    await settle();
    expect(starts, hasLength(2));
    starts.last.complete(true);
    await settle();
  });

  test(
    'disposal of an old session cannot unregister a newer stop event',
    () async {
      final old = active();
      await settle();
      final next = active();
      addTearDown(next.dispose);
      await settle();
      starts[0].complete(true);
      starts[1].complete(true);
      await settle();
      final ids = calls
          .where((c) => c.method == 'start')
          .map((c) => c.arguments)
          .toList();
      old.dispose();
      next.didChangeAppLifecycleState(AppLifecycleState.detached);
      await stopped(ids[0]);
      expect(next.canSample, isTrue);
      await stopped(ids[1]);
      expect(next.canSample, isFalse);
    },
  );
}
