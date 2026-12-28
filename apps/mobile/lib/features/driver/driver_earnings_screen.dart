import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_dimensions.dart';
import '../../core/format/money_format.dart';
import '../../core/widgets/empty_state_card.dart';
import '../../data/providers/repository_providers.dart';
import '../../data/remote/supabase_ride_repository.dart';

/// Cash earnings from this driver's completed server trips only.
///
/// The totals come from the server (`driver_earnings_summary`), so they cover
/// every completed trip however much history the phone holds. Until the
/// server answers, show only labeled partial totals from available trips or
/// explicitly show that the totals are unavailable.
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
  bool _summaryLoading = false;
  bool _summaryFailed = false;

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

  void _refreshIfChanged({bool force = false}) {
    final rides = _rides;
    if (rides == null) return;
    final key = _keyFor(rides);
    if (!force && key == _completedKey) return;
    _completedKey = key;
    _summaryLoading = true;
    _summaryFailed = false;
    final request = ++_request;
    unawaited(
      rides
          .loadEarningsSummary()
          .timeout(const Duration(seconds: 15))
          .then((earnings) {
            if (mounted && request == _request && identical(rides, _rides)) {
              setState(() {
                _earnings = earnings;
                _summaryLoading = false;
              });
            }
          })
          .catchError((Object _) {
            // Keep the last server totals, or explicitly labeled partial data.
            if (mounted && request == _request && identical(rides, _rides)) {
              setState(() {
                _summaryLoading = false;
                _summaryFailed = true;
              });
            }
          }),
    );
  }

  void _attach(SupabaseRideRepository? rides) {
    if (identical(rides, _rides)) return;
    _rides?.removeListener(_refreshIfChanged);
    _rides = rides;
    _earnings = rides?.lastEarnings;
    _completedKey = null;
    _summaryLoading = false;
    _summaryFailed = false;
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
              // Same empty state as the other screens, with its padding: the
              // bare text ran to the screen edges on a small phone.
              return const EmptyStateCard(
                fullPage: true,
                icon: Icons.payments_outlined,
                title: 'Earnings unavailable',
                message: 'Connect your driver account to see real earnings.',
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
            int? total(List<Map<String, dynamic>> trips) {
              final fares = trips.map(_fare).whereType<int>();
              if (fares.isEmpty) return null;
              return fares.fold<int>(0, (sum, fare) => sum + fare);
            }

            final server = _earnings;
            final partial = server == null;
            final cached =
                server != null && (_summaryLoading || _summaryFailed);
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
                if (_summaryLoading || _summaryFailed) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    _summaryLoading
                        ? 'Checking server totals'
                        : cached
                        ? 'Last confirmed server totals'
                        : 'Server totals unavailable',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    cached
                        ? 'These amounts may be out of date.'
                        : 'Only fares from trips available on this device can be shown.',
                  ),
                  if (_summaryFailed)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () =>
                            setState(() => _refreshIfChanged(force: true)),
                        child: const Text('Retry'),
                      ),
                    ),
                ],
                const SizedBox(height: AppSpacing.lg),
                Text(
                  partial
                      ? 'Today (available trips)'
                      : cached
                      ? 'Last confirmed daily total'
                      : 'Today',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  todayCentavos == null
                      ? 'Unavailable'
                      : formatCentavos(todayCentavos),
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                Text(
                  partial && todayTrips == 0
                      ? 'No available completed trips today'
                      : '$todayTrips completed ${todayTrips == 1 ? 'trip' : 'trips'}',
                ),
                const Divider(height: AppSpacing.xl),
                Text(
                  partial
                      ? 'Available completed trips'
                      : cached
                      ? 'Last confirmed total'
                      : 'All completed trips',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  totalCentavos == null
                      ? 'Unavailable'
                      : formatCentavos(totalCentavos),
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
                  Text(
                    server?.totalTrips == 0 && !cached
                        ? 'No completed trips yet.'
                        : 'No recent completed trips available on this device.',
                  )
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
