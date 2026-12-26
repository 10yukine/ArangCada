import 'package:arangcada/core/widgets/rated_avatar.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the average, "New" below three ratings, or nothing', (
    tester,
  ) async {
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
  });
}
