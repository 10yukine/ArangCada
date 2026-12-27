import 'package:arangcada/data/mock/demo_state.dart';
import 'package:arangcada/data/providers/repository_providers.dart';
import 'package:arangcada/domain/models/demo_user.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const first = DemoUser(
    email: 'one@arangcada.demo',
    displayName: 'First',
    role: DemoRole.commuter,
  );
  const second = DemoUser(
    email: 'two@arangcada.demo',
    displayName: 'Second',
    role: DemoRole.driver,
  );

  test(
    'account repositories change with sign-in, not ordinary trip or profile updates',
    () async {
      final state = DemoState(initialUser: first);
      addTearDown(state.dispose);
      final container = ProviderContainer(
        overrides: [demoStateProvider.overrideWithValue(state)],
      );
      addTearDown(container.dispose);
      final places = container.listen(savedPlacesRepositoryProvider, (_, _) {});
      final initial = places.read();
      expect(initial.accountId, 'demo:one@arangcada.demo');
      state.bookingChanged();
      state.setCurrentUser(
        first.copyWithAvatarUrl('https://example.test/avatar'),
      );
      await container.pump();
      expect(places.read(), same(initial));
      state.reset();
      await container.pump();
      expect(places.read().accountId, isNull);
      state.setCurrentUser(second);
      await container.pump();
      expect(places.read().accountId, 'demo:two@arangcada.demo');
    },
  );
}
