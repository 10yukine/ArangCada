import 'package:arangcada_admin/admin_controller.dart';
import 'package:arangcada_admin/main.dart';
import 'package:arangcada_admin/models.dart';
import 'package:arangcada_admin/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart'
    show MapLibreMethodChannel, MapLibrePlatform;

import 'support/admin_fixture.dart';

// Found by rendering the console's loading, failed and long-text states.

class _MapNeverCreated extends MapLibreMethodChannel {
  @override
  void dispose() {
    try {
      super.dispose();
    } on Error {
      // The channel was never opened.
    }
  }
}

const _failure =
    'Connected records could not be refreshed. Check your administrator scope and deployed database migrations.';

class _Loading extends AdminController {
  @override
  AdminState build() => emptyAdminState.copyWith(loading: true);
}

class _Failed extends AdminController {
  @override
  AdminState build() => emptyAdminState.copyWith(connectionError: _failure);
}

class _StaleEmpty extends AdminController {
  @override
  AdminState build() =>
      emptyAdminState.copyWith(loadedOnce: true, connectionError: _failure);
}

class _Long extends AdminController {
  @override
  AdminState build() {
    final base = testAdminState();
    return base.copyWith(
      drivers: [
        Driver(
          id: '900',
          name: 'Ma. Teresita Concepcion Villanueva-Dela Rosa Santiago',
          toda:
              'Barangay Real-Halang-Parian Tricycle Operators and Drivers Association',
          phone: '0917 555 0900',
          plate: 'TRI-12345',
          status: DriverStatus.review,
          documents: 3,
          enrollmentCode: 'AC-2026-0900',
          updated: DateTime(2026, 8, 22),
        ),
        ...base.drivers,
      ],
    );
  }
}

void main() {
  MapLibrePlatform.createInstance = _MapNeverCreated.new;
  tearDown(() => auth.value = null);

  Future<void> open(
    WidgetTester tester,
    String route,
    AdminController Function() controller, {
    Size size = const Size(1440, 900),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    auth.value = const AdminSession(name: 'LGU', role: AdminRole.lgu);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminProvider.overrideWith(controller)],
        child: AdminApp(initialLocation: route),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets(
    'a failed refresh is said on every page, not just the dashboard',
    (tester) async {
      for (final route in ['/safety', '/drivers', '/reviews']) {
        await open(tester, route, _Failed.new);
        expect(
          find.textContaining('could not be refreshed. This page may be out'),
          findsOneWidget,
          reason: route,
        );
        expect(find.text('Retry'), findsOneWidget, reason: route);
      }
      await open(tester, '/dashboard', _Failed.new);
      expect(find.textContaining('This page may be out'), findsNothing);
      expect(find.textContaining('all caught up'), findsNothing);
      expect(
        find.textContaining('could not be loaded. Retry above'),
        findsOneWidget,
      );
    },
  );

  testWidgets('the dashboard claims nothing while records are loading', (
    tester,
  ) async {
    await open(tester, '/dashboard', _Loading.new);
    expect(find.textContaining('all caught up'), findsNothing);
    expect(find.text('Loading reports and applications…'), findsOneWidget);
    expect(find.text('0'), findsNothing);
    expect(find.text('–'), findsNWidgets(4));
  });

  testWidgets('a long name or TODA is capped so Status and Manage stay in view', (
    tester,
  ) async {
    await open(tester, '/drivers', _Long.new);
    // The two columns are capped, so a full association name cannot widen
    // the table past what ordinary rows need; the rest shows on hover.
    final name = find.text(
      'Ma. Teresita Concepcion Villanueva-Dela Rosa Santiago',
    );
    final toda = find.text(
      'Barangay Real-Halang-Parian Tricycle Operators and Drivers Association',
    );
    expect(tester.getSize(name).width, lessThanOrEqualTo(260));
    expect(tester.getSize(toda).width, lessThanOrEqualTo(220));
    expect(
      find.byTooltip(
        'Barangay Real-Halang-Parian Tricycle Operators and Drivers Association',
      ),
      findsOneWidget,
    );
  });

  testWidgets('an empty card after a failed refresh never reads as none', (
    tester,
  ) async {
    await open(tester, '/safety', _Failed.new);
    expect(find.text('No safety reports in this scope.'), findsNothing);
    expect(find.text('Safety reports could not be loaded.'), findsOneWidget);
    expect(find.text('Complaints could not be loaded.'), findsOneWidget);
    await open(tester, '/drivers', _Failed.new);
    expect(find.text('Drivers could not be loaded.'), findsOneWidget);
    await open(tester, '/reviews', _Failed.new);
    expect(find.text('Reviews could not be loaded.'), findsOneWidget);
    await open(tester, '/safety', _StaleEmpty.new);
    expect(
      find.text('No safety reports in this scope. This may be out of date.'),
      findsOneWidget,
    );
  });
}
