import 'package:arangcada/core/widgets/rated_avatar.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('trip rating overlaps the photo without covering its center', (
    tester,
  ) async {
    const photo = SizedBox.square(dimension: 44);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          averageRatingProvider.overrideWith(
            (ref, id) => (average: 4.8, total: 12),
          ),
        ],
        child: const MaterialApp(
          home: Center(
            child: RatedAvatar(avatar: photo, tripId: 'active'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final face = tester.getRect(find.byWidget(photo));
    final badge = tester.getRect(find.byType(Tooltip));
    expect(badge.top, greaterThan(face.center.dy));
    expect(badge.top, lessThan(face.bottom));
    expect(badge.bottom - face.bottom, inInclusiveRange(1, 10));
  });

  testWidgets(
    'own rating is distinct from a missing trip and an unavailable average',
    (tester) async {
      for (final available in [true, false]) {
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(available),
            overrides: [
              averageRatingProvider.overrideWith(
                (ref, tripId) => available ? (average: 4.7, total: 8) : null,
              ),
            ],
            child: const MaterialApp(
              home: Row(
                children: [
                  RatedAvatar.own(avatar: Text('You')),
                  RatedAvatar(avatar: Text('Passenger'), tripId: null),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('4.7'), available ? findsOneWidget : findsNothing);
        expect(find.text('—'), findsNWidgets(available ? 1 : 2));
        expect(
          find.byIcon(Icons.star_rounded),
          available ? findsOneWidget : findsNothing,
        );
        expect(find.text('New'), findsNothing);
        expect(
          find.byTooltip(
            available
                ? 'Your rating is 4.7 out of 5 from 8 ratings'
                : 'Your rating is unavailable',
          ),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets(
    'shows average, "New" below three ratings, or an unavailable badge',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            averageRatingProvider.overrideWith(
              (ref, tripId) => switch (tripId) {
                'rated' => (average: 4.25, total: 12),
                'new' => (average: null, total: 2),
                _ => null,
              },
            ),
          ],
          child: const MaterialApp(
            home: Row(
              children: [
                RatedAvatar(avatar: Text('A'), tripId: 'rated'),
                RatedAvatar(avatar: Text('B'), tripId: 'new'),
                RatedAvatar(avatar: Text('C')),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('4.3'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
    },
  );
}
