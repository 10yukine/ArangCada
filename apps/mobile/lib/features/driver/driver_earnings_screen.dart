import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_dimensions.dart';
import '../../core/format/money_format.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/remote/supabase_ride_repository.dart';

/// Cash earnings from this driver's completed server trips only.
///
/// The totals come from the server (`driver_earnings_summary`), so they cover
/// every completed trip however much history the phone holds. Until the
/// server answers, or when it can't be reached, the screen adds up the trips
/// the phone has, as it did before.
class DriverEarningsScreen extends ConsumerStatefulWidget {
  const DriverEarningsScreen({super.key});

  @override
  ConsumerState<DriverEarningsScreen> createState() =>
      _DriverEarningsScreenState();
}

class _DriverEarningsScreenState extends ConsumerState<DriverEarningsScreen> {
  SupabaseRideRepository? _rides;
  DriverEarnings? _earnings;
  String? _completedKey;
  int _request = 0;

  int? _fare(Map<String, dynamic> trip) {
    final pesos = trip['final_fare'];
    return pesos is num
        ? ((pesos - ((trip['system_fee'] as num?) ?? 0)) * 100).round()
        : null;
  }

  /// Changes when a trip completes, so the totals are asked for again.
  String _keyFor(SupabaseRideRepository rides) {
    final completed = rides.trips.where((t) => t['status'] == 'completed');
    return '${completed.length}:${completed.firstOrNull?['id']}';
  }

  void _refreshIfChanged() {
    final rides = _rides;
    if (rides == null) return;
    final key = _keyFor(rides);
    if (key == _completedKey) return;
    _completedKey = key;
    final request = ++_request;
    unawaited(
      rides
          .loadEarningsSummary()
          .then((earnings) {
            if (mounted && request == _request && identical(rides, _rides)) {
              setState(() => _earnings = earnings);
            }
          })
          .catchError((Object _) {
            // Keep the last server totals, or the phone's own sum.
          }),
    );
  }

  void _attach(SupabaseRideRepository? rides) {
    if (identical(rides, _rides)) return;
    _rides?.removeListener(_refreshIfChanged);
    _rides = rides;
    _earnings = rides?.lastEarnings;
    _completedKey = null;
    rides?.addListener(_refreshIfChanged);
    _refreshIfChanged();
  }

  @override
  void dispose() {
    _rides?.removeListener(_refreshIfChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(demoStateProvider);
    final rides = ref.watch(liveRideRepositoryProvider);
    _attach(rides);
    return Scaffold(
      appBar: AppBar(title: const Text('Earnings')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([state, rides]),
          builder: (context, _) {
            if (rides == null) {
              return const Center(
                child: Text(
                  'Connect your driver account to see real earnings.',
                ),
              );
            }
            final completed = rides.trips
                .where((trip) => trip['status'] == 'completed')
                .toList();
            final now = DateTime.now();
            final today = completed.where((trip) {
              final date = DateTime.tryParse(
                trip['completed_at'] as String? ?? '',
              )?.toLocal();
              return date != null &&
                  date.year == now.year &&
                  date.month == now.month &&
                  date.day == now.day;
            }).toList();
            int total(List<Map<String, dynamic>> trips) =>
                trips.fold(0, (sum, trip) => sum + (_fare(trip) ?? 0));
            final server = _earnings;
            final todayCentavos = server?.todayCentavos ?? total(today);
            final todayTrips = server?.todayTrips ?? today.length;
            final totalCentavos = server?.totalCentavos ?? total(completed);
            return ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                Text(
                  'Cash earnings',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: AppSpacing.xs),
                const Text(
                  'Completed trip fares less system fees. Fuel and other operating costs are not deducted.',
                ),
                const SizedBox(height: AppSpacing.lg),
                Text('Today', style: Theme.of(context).textTheme.titleMedium),
                Text(
                  formatCentavos(todayCentavos),
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                Text(
                  '$todayTrips completed ${todayTrips == 1 ? 'trip' : 'trips'}',
                ),
                const Divider(height: AppSpacing.xl),
                Text(
                  'All completed trips',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  formatCentavos(totalCentavos),
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: AppSpacing.lg),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Recent trips',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    TextButton(
                      onPressed: () => context.go('/driver/trips'),
                      child: const Text('Trip history'),
                    ),
                  ],
                ),
                if (completed.isEmpty)
                  const Text('No completed trips yet.')
                else
                  for (final trip in completed.take(3))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${trip['pickup_label'] ?? 'Pickup'} → ${trip['destination_label'] ?? 'Destination'}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        _fare(trip) == null
                            ? 'Fare unavailable'
                            : formatCentavos(_fare(trip)!),
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}
