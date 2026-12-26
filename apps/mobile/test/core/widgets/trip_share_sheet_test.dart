import 'package:arangcada/app/theme/app_theme.dart';
import 'package:arangcada/core/widgets/trip_share_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _open(
  WidgetTester tester,
  Future<Uri> Function() link, {
  Future<void> Function()? revoke,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.current,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showTripShareSheet(
                context,
                createLink: link,
                revokeLink: revoke,
              ),
              child: const Text('Share'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Share'));
  await tester.pumpAndSettle();
}

void main() {
  test('new tracking links keep the token out of the HTTP request', () {
    expect(
      tripTrackingUri('abc_123-x').toString(),
      'https://track.arangcada.app/#t=abc_123-x',
    );
  });

  testWidgets('copies the live link for any chat app', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _open(tester, () async => tripTrackingUri('tok123'));
    expect(find.text('https://track.arangcada.app/#t=tok123'), findsOneWidget);

    await tester.tap(find.text('Copy link'));
    await tester.pump();
    expect(copied, 'https://track.arangcada.app/#t=tok123');
    expect(find.text('Link copied'), findsOneWidget);
  });

  testWidgets('shows the server refusal as a sentence', (tester) async {
    await _open(
      tester,
      () async => throw const PostgrestException(
        message: 'this trip has already ended',
        code: '22023',
      ),
    );
    expect(find.text('This trip has already ended.'), findsOneWidget);
    expect(find.text('Copy link'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('only reports sharing stopped after server confirmation', (
    tester,
  ) async {
    var attempts = 0;
    await _open(
      tester,
      () async => tripTrackingUri('original'),
      revoke: () async {
        if (++attempts == 1) throw Exception('offline');
      },
    );
    await tester.ensureVisible(find.text('Stop sharing'));
    await tester.tap(find.text('Stop sharing'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not confirm'), findsOneWidget);
    expect(find.text('Sharing stopped'), findsNothing);
    await tester.ensureVisible(find.text('Stop sharing'));
    await tester.tap(find.text('Stop sharing'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Sharing stopped'), findsOneWidget);
    expect(find.text('Copy link'), findsNothing);
    expect(find.textContaining('original'), findsNothing);
  });

  testWidgets(
    'server internals stay private and revocation remains available',
    (tester) async {
      await _open(
        tester,
        () async => throw const PostgrestException(
          message: 'private detail',
          code: 'XX000',
        ),
        revoke: () async {},
      );
      expect(find.textContaining('private detail'), findsNothing);
      expect(find.text('Stop sharing'), findsOneWidget);
    },
  );
}
