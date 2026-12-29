import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'admin_controller.dart';
import 'models.dart';
import 'session.dart';
import 'theme.dart';
import 'toda_marks.dart';
import 'tricycle_icon.dart';
import 'widgets.dart';

@visibleForTesting
const dashboardMapGesturesEnabled = true;

class LiveMapScreen extends ConsumerStatefulWidget {
  const LiveMapScreen({this.reportId, super.key});

  /// A safety report to open the map on, at the spot it was sent from.
  final String? reportId;

  @override
  ConsumerState<LiveMapScreen> createState() => _LiveMapScreenState();
}

class _LiveMapScreenState extends ConsumerState<LiveMapScreen> {
  static const mapTilerKey = String.fromEnvironment('MAPTILER_KEY');
  static const rideSource = 'active-rides';
  static const reportSource = 'report-spot';
  static const osmStyle = '''{
    "version": 8,
    "sources": {
      "osm": {
        "type": "raster",
        "tiles": ["https://tile.openstreetmap.org/{z}/{x}/{y}.png"],
        "tileSize": 256,
        "maxzoom": 19,
        "attribution": "© OpenStreetMap contributors"
      }
    },
    "layers": [{"id": "osm", "type": "raster", "source": "osm"}]
  }''';
  MapLibreMapController? mapController;
  bool styleReady = false;
  String filter = 'All rides';
  String? mapError;
  final _letters = <String>{};

  /// The dot under the pointer, or the one last tapped.
  ({String id, Point<double> at})? _pointedAt;

  SafetyReport? get report => widget.reportId == null
      ? null
      : ref
            .read(adminProvider.notifier)
            .visibleReports(auth.value!)
            .where((report) => report.id == widget.reportId)
            .firstOrNull;

  Map<String, TodaMark> get marks {
    final state = ref.read(adminProvider);
    return TodaMark.forAll([
      for (final boundary in state.boundaries) boundary.name,
      for (final driver in state.drivers) driver.toda,
      for (final ride in state.rides) ride.toda,
    ]);
  }

  Driver? _driver(String? id) => id == null
      ? null
      : ref.read(adminProvider).drivers.where((d) => d.id == id).firstOrNull;

  /// Name, body number, TODA and state of the dot called [id].
  ({String title, String detail, TodaMark? mark})? _dot(String id) {
    if (id.startsWith('driver:')) {
      final driver = _driver(id.substring(7));
      if (driver == null) return null;
      return (
        title: driver.name,
        detail:
            'Body ${driver.bodyNumber ?? 'not recorded'} · ${driver.toda}\n'
            'Available',
        mark: marks[driver.toda],
      );
    }
    final ride = scopedRides.where((ride) => ride.id == id).firstOrNull;
    if (ride == null) return null;
    return (
      title: ride.driver,
      detail:
          'Body ${_driver(ride.driverId)?.bodyNumber ?? 'not recorded'} · '
          '${ride.toda}\n${ride.status} with ${ride.rider} · seen '
          '${ride.updatedMinutes == 0 ? 'just now' : '${ride.updatedMinutes} min ago'}',
      mark: marks[ride.toda],
    );
  }

  static String get mapStyle => mapTilerKey.isEmpty
      ? osmStyle
      : 'https://api.maptiler.com/maps/streets-v2/style.json?key=$mapTilerKey';

  String get styleUrl => mapStyle;

  List<Ride> get scopedRides {
    final rides = ref.read(adminProvider.notifier).visibleRides(auth.value!);
    return filter == 'All rides'
        ? rides
        : rides.where((ride) => ride.status == filter).toList();
  }

  List<Driver> get onlineDrivers => ref
      .read(adminProvider.notifier)
      .scopedDrivers(auth.value!)
      .where(
        (driver) =>
            driver.online &&
            driver.latitude != null &&
            driver.longitude != null,
      )
      .toList();

  Map<String, dynamic> rideGeoJson(String? selected) => {
    'type': 'FeatureCollection',
    'features': [
      for (final ride in scopedRides)
        if ((ride.latitude, ride.longitude) case (final lat?, final lng?))
          {
            'type': 'Feature',
            'id': ride.id,
            'properties': {
              'id': ride.id,
              'selected': ride.id == selected,
              'status': ride.status,
              'kind': 'ride',
              ...?_look(ride.toda),
            },
            'geometry': {
              'type': 'Point',
              'coordinates': [lng, lat],
            },
          },
      for (final driver in onlineDrivers)
        if (!scopedRides.any((ride) => ride.driverId == driver.id))
          {
            'type': 'Feature',
            'id': 'driver:${driver.id}',
            'properties': {
              'id': 'driver:${driver.id}',
              'selected': false,
              'status': 'Available',
              'kind': 'driver',
              ...?_look(driver.toda),
            },
            'geometry': {
              'type': 'Point',
              'coordinates': [driver.longitude, driver.latitude],
            },
          },
    ],
  };

  Map<String, dynamic>? _look(String toda) {
    final mark = marks[toda];
    return mark == null
        ? null
        : {'color': mark.hex, 'letter': 'letter-${mark.letter}'};
  }

  /// The map style has no fonts of its own, so each letter is drawn as a small
  /// picture the first time a TODA needs it.
  Future<void> _addLetters() async {
    for (final mark in marks.values) {
      if (!_letters.add(mark.letter)) continue;
      const size = 44.0;
      final recorder = ui.PictureRecorder();
      final text = TextPainter(
        text: TextSpan(
          text: mark.letter,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 26,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(
        Canvas(recorder),
        Offset((size - text.width) / 2, (size - text.height) / 2),
      );
      final image = await recorder.endRecording().toImage(44, 44);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) continue;
      await mapController?.addImage(
        'letter-${mark.letter}',
        png.buffer.asUint8List(),
      );
    }
  }

  Map<String, dynamic> get _reportGeoJson => {
    'type': 'FeatureCollection',
    'features': [
      if (report case SafetyReport(:final latitude?, :final longitude?))
        {
          'type': 'Feature',
          'id': 'report',
          'properties': <String, dynamic>{},
          'geometry': {
            'type': 'Point',
            'coordinates': [longitude, latitude],
          },
        },
    ],
  };

  Future<void> _goTo(double latitude, double longitude) async {
    await mapController?.animateCamera(
      CameraUpdate.newLatLngZoom(LatLng(latitude, longitude), 16.5),
    );
  }

  @override
  void didUpdateWidget(LiveMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reportId == widget.reportId || !styleReady) return;
    unawaited(mapController?.setGeoJsonSource(reportSource, _reportGeoJson));
    if (report case SafetyReport(:final latitude?, :final longitude?)) {
      unawaited(_goTo(latitude, longitude));
    }
  }

  Future<void> loadLayers() async {
    final controller = mapController;
    if (controller == null) return;
    try {
      final state = ref.read(adminProvider);
      await controller.addGeoJsonSource(
        rideSource,
        rideGeoJson(state.selectedRide),
        promoteId: 'id',
      );
      // The spot a report came from: a wide red ring under the dots. A ring is
      // never a tricycle, so "then" and "now" cannot be mixed up.
      await controller.addGeoJsonSource(reportSource, _reportGeoJson);
      await controller.addCircleLayer(
        reportSource,
        'report-ring',
        const CircleLayerProperties(
          circleRadius: 24,
          circleColor: '#C22F26',
          circleOpacity: 0.18,
          circleStrokeColor: '#C22F26',
          circleStrokeWidth: 4,
        ),
      );
      // Fill: which TODA. Edge: white while available, dark while on a trip.
      await controller.addCircleLayer(
        rideSource,
        'ride-circles',
        const CircleLayerProperties(
          circleRadius: [
            'case',
            ['get', 'selected'],
            16,
            12,
          ],
          circleColor: [
            'coalesce',
            ['get', 'color'],
            '#0F1A28',
          ],
          circleStrokeWidth: 3,
          circleStrokeColor: [
            'case',
            [
              '==',
              ['get', 'kind'],
              'driver',
            ],
            '#FFFFFF',
            '#0F1A28',
          ],
        ),
        enableInteraction: true,
      );
      await _addLetters();
      await controller.addSymbolLayer(
        rideSource,
        'ride-letters',
        const SymbolLayerProperties(
          iconImage: ['get', 'letter'],
          iconSize: 0.5,
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
        enableInteraction: false,
      );
      controller.onFeatureHover.add((point, _, id, _, type) {
        if (!mounted) return;
        setState(
          () => _pointedAt = type == HoverEventType.leave
              ? null
              : (id: id, at: point),
        );
      });
      controller.onFeatureTapped.add((
        point,
        coordinates,
        id,
        layerId,
        annotation,
      ) {
        if (layerId != 'ride-circles') return;
        // Touch screens have no pointer to hover with.
        if (mounted) setState(() => _pointedAt = (id: id, at: point));
        if (!id.startsWith('driver:')) selectRide(id);
      });
      if (mounted) {
        setState(() {
          styleReady = true;
          mapError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => mapError =
              'The map loaded, but its prototype layers could not be drawn.',
        );
      }
    }
  }

  Future<void> syncRides() async {
    if (!styleReady || mapController == null) return;
    await _addLetters();
    await mapController!.setGeoJsonSource(
      rideSource,
      rideGeoJson(ref.read(adminProvider).selectedRide),
    );
  }

  Future<void> selectRide(String id) async {
    ref.read(adminProvider.notifier).selectRide(id);
    await syncRides();
    final ride = ref
        .read(adminProvider)
        .rides
        .firstWhere((item) => item.id == id);
    if ((ride.latitude, ride.longitude) case (final lat?, final lng?)) {
      await mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(lat, lng), 14.5),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(adminProvider);
    ref.listen(
      adminProvider.select((value) => value.selectedRide),
      (_, _) => syncRides(),
    );
    ref.listen(
      adminProvider.select((value) => value.rides),
      (_, _) => syncRides(),
    );
    ref.listen(
      adminProvider.select((value) => value.drivers),
      (_, _) => syncRides(),
    );
    final liveDrivers = onlineDrivers;
    final report = this.report;
    final centerLatitude =
        report?.latitude ??
        scopedRides.firstOrNull?.latitude ??
        liveDrivers.firstOrNull?.latitude ??
        14.2094;
    final centerLongitude =
        report?.longitude ??
        scopedRides.firstOrNull?.longitude ??
        liveDrivers.firstOrNull?.longitude ??
        121.1647;
    final selected = state.selectedRide == null
        ? null
        : scopedRides
              .where((ride) => ride.id == state.selectedRide)
              .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeading(
          title: 'Live dispatch map',
          subtitle: 'Inspect live commuter requests and driver GPS.',
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, constraints) {
            final stack = constraints.maxWidth < 980;
            final map = Panel(
              padding: EdgeInsets.zero,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: stack ? 500 : 650,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Semantics(
                          label:
                              'Interactive MapLibre dispatch map with ${scopedRides.length} visible live rides',
                          child: MapLibreMap(
                            styleString: styleUrl,
                            initialCameraPosition: CameraPosition(
                              target: LatLng(centerLatitude, centerLongitude),
                              zoom: report?.latitude == null ? 13.2 : 16.5,
                            ),
                            onMapCreated: (controller) =>
                                mapController = controller,
                            onStyleLoadedCallback: loadLayers,
                            compassEnabled: true,
                            rotateGesturesEnabled: true,
                            tiltGesturesEnabled: false,
                            minMaxZoomPreference: const MinMaxZoomPreference(
                              10,
                              18,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 14,
                        left: 14,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(99),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x22000000),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  color: context.adminColor(
                                    AdminColors.success,
                                  ),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                styleReady ? 'Map connected' : 'Loading map…',
                                // The pill stays white over the map in both
                                // themes, so its text stays dark too.
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(color: AdminColors.ink),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_pointedAt case final pointed?)
                        if (_dot(pointed.id) case final dot?)
                          _DotLabel(at: pointed.at, dot: dot),
                      if (mapError != null)
                        Positioned(
                          left: 14,
                          right: 14,
                          bottom: 14,
                          child: Material(
                            color: context.adminColor(AdminColors.dangerTint),
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.warning_amber,
                                    color: context.adminColor(
                                      AdminColors.danger,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(mapError!)),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
            final side = SizedBox(
              width: stack ? double.infinity : 340,
              child: Column(
                children: [
                  if (report != null) ...[
                    _ReportPanel(
                      report: report,
                      driver: _driver(report.driverId),
                      onGoTo: _goTo,
                    ),
                    const SizedBox(height: 14),
                  ],
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Active rides',
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            const SizedBox(width: 8),
                            StatusPill(
                              '${scopedRides.length} visible',
                              tone: StatusTone.brand,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: filter,
                          decoration: const InputDecoration(
                            labelText: 'Filter map',
                          ),
                          items: [
                            for (final item in const [
                              'All rides',
                              'En route',
                              'Arriving',
                              'On trip',
                            ])
                              DropdownMenuItem(value: item, child: Text(item)),
                          ],
                          onChanged: (value) {
                            setState(() => filter = value!);
                            if (state.selectedRide != null &&
                                !scopedRides.any(
                                  (ride) => ride.id == state.selectedRide,
                                )) {
                              ref.read(adminProvider.notifier).selectRide(null);
                            } else {
                              syncRides();
                            }
                          },
                        ),
                        const SizedBox(height: 10),
                        for (final ride in scopedRides)
                          _RideCard(
                            ride: ride,
                            selected: ride.id == state.selectedRide,
                            onTap: () => selectRide(ride.id),
                          ),
                      ],
                    ),
                  ),
                  if (selected != null) ...[
                    const SizedBox(height: 14),
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  selected.id,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                              StatusPill(
                                selected.status,
                                tone: StatusTone.success,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          _MapDetailRow(Icons.badge_outlined, selected.driver),
                          _MapDetailRow(Icons.person_outline, selected.rider),
                          _MapDetailRow(Icons.groups_outlined, selected.toda),
                          _MapDetailRow(
                            Icons.update,
                            'Updated ${selected.updatedMinutes} min ago',
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () {
                              ref.read(adminProvider.notifier).selectRide(null);
                              syncRides();
                            },
                            icon: const Icon(Icons.close),
                            label: const Text('Clear selection'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Online drivers',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            StatusPill(
                              '${liveDrivers.length} sharing GPS',
                              tone: StatusTone.success,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (liveDrivers.isEmpty)
                          const Text(
                            'No online drivers are currently sharing a location.',
                          )
                        else
                          for (final driver in liveDrivers)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: switch (marks[driver.toda]) {
                                final mark? => TodaBadge(mark),
                                _ => null,
                              },
                              title: Text(driver.name),
                              subtitle: Text(
                                'Body ${driver.bodyNumber ?? 'not recorded'} · ${driver.toda}',
                              ),
                              onTap: () =>
                                  _goTo(driver.latitude!, driver.longitude!),
                            ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _MapKey(marks.values),
                ],
              ),
            );
            return stack
                ? Column(children: [map, const SizedBox(height: 14), side])
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: map),
                      const SizedBox(width: 16),
                      side,
                    ],
                  );
          },
        ),
      ],
    );
  }
}

/// Who the pointed-at dot is, beside it.
class _DotLabel extends StatelessWidget {
  const _DotLabel({required this.at, required this.dot});
  final Point<double> at;
  final ({String title, String detail, TodaMark? mark}) dot;

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: IgnorePointer(
      child: CustomSingleChildLayout(
        delegate: _BesideDot(Offset(at.x, at.y)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Material(
            elevation: 6,
            color: context.adminColor(AdminColors.surface),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (dot.mark case final mark?) ...[
                    TodaBadge(mark),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dot.title,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        Text(
                          dot.detail,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Above the dot, or below it near the top edge, and always inside the map.
class _BesideDot extends SingleChildLayoutDelegate {
  const _BesideDot(this.dot);
  final Offset dot;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final above = dot.dy - child.height - 20;
    return Offset(
      (dot.dx - child.width / 2).clamp(8, max(8, size.width - child.width - 8)),
      above < 8 ? dot.dy + 20 : above,
    );
  }

  @override
  bool shouldRelayout(_BesideDot old) => old.dot != dot;
}

class _MapKey extends StatelessWidget {
  const _MapKey(this.marks);
  final Iterable<TodaMark> marks;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Map key', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        for (final mark in marks)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                TodaBadge(mark),
                const SizedBox(width: 10),
                Expanded(child: Text(mark.name)),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Text(
          'White edge: available. Dark edge: on a trip. Red ring: where a '
          'report was sent from.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}

/// Metres between two points, near enough at city scale.
double metresBetween(double lat1, double lng1, double lat2, double lng2) {
  const metresPerDegree = 111320.0;
  final dy = (lat2 - lat1) * metresPerDegree;
  final dx = (lng2 - lng1) * metresPerDegree * cos(lat1 * pi / 180);
  return sqrt(dx * dx + dy * dy);
}

/// Who is involved in a report, and "then" beside "now".
class _ReportPanel extends StatelessWidget {
  const _ReportPanel({
    required this.report,
    required this.driver,
    required this.onGoTo,
  });
  final SafetyReport report;
  final Driver? driver;
  final Future<void> Function(double latitude, double longitude) onGoTo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fromDriver = report.reporterRole == 'driver';
    final body = driver?.bodyNumber;
    final driverLine = '${report.driver}${body == null ? '' : ', body $body'}';
    final spot = (report.latitude, report.longitude);
    // Not `online`: that is off for the whole of a trip, which is when an SOS
    // is sent. A recent position is what counts.
    final fresh =
        driver != null &&
        DateTime.now().difference(driver!.updated) < const Duration(minutes: 3);
    final now = fresh ? (driver?.latitude, driver?.longitude) : (null, null);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(safetyReportLabel(report.id), style: theme.textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(report.summary),
          if (report.afterTrip) ...[
            const SizedBox(height: 6),
            Text(
              afterTripSosNote,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 10),
          _MapDetailRow(
            Icons.campaign_outlined,
            'Sent by ${fromDriver ? 'the driver, $driverLine' : 'the commuter, ${report.rider}'}',
          ),
          _MapDetailRow(
            Icons.person_search_outlined,
            'On a trip with ${fromDriver ? 'the commuter, ${report.rider}' : 'the driver, $driverLine'}',
          ),
          _MapDetailRow(Icons.groups_outlined, report.toda),
          const Divider(height: 24),
          Text('Then', style: theme.textTheme.titleSmall),
          _MapDetailRow(
            Icons.radio_button_checked,
            spot.$1 == null
                ? 'No location was sent with this report.'
                : 'Red ring, ${shortTime(report.created)}',
          ),
          Text('Now', style: theme.textTheme.titleSmall),
          _MapDetailRow(Icons.electric_rickshaw_outlined, switch ((spot, now)) {
            ((final a?, final b?), (final c?, final d?)) =>
              'The tricycle is ${metresBetween(a, b, c, d).round()} m from '
                  'that spot.',
            (_, (_?, _?)) => 'The tricycle is sharing its location.',
            _ => 'The tricycle is not sharing its location.',
          }),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (spot case (final latitude?, final longitude?))
                OutlinedButton(
                  onPressed: () => onGoTo(latitude, longitude),
                  child: const Text('Report spot'),
                ),
              if (now case (final latitude?, final longitude?))
                OutlinedButton(
                  onPressed: () => onGoTo(latitude, longitude),
                  child: const Text('Tricycle now'),
                ),
              TextButton(
                onPressed: () => context.go('/live-map'),
                child: const Text('Close report'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class DashboardMapPreview extends StatefulWidget {
  const DashboardMapPreview({
    super.key,
    required this.rides,
    this.connected = false,
  });

  final List<Ride> rides;
  final bool connected;

  @override
  State<DashboardMapPreview> createState() => _DashboardMapPreviewState();
}

class _DashboardMapPreviewState extends State<DashboardMapPreview> {
  static const source = 'dashboard-active-rides';
  MapLibreMapController? controller;
  bool sourceReady = false;
  bool failed = false;

  Map<String, dynamic> get rideGeoJson => {
    'type': 'FeatureCollection',
    'features': [
      for (final ride in widget.rides)
        if ((ride.latitude, ride.longitude) case (final lat?, final lng?))
          {
            'type': 'Feature',
            'id': ride.id,
            'properties': {'id': ride.id},
            'geometry': {
              'type': 'Point',
              'coordinates': [lng, lat],
            },
          },
    ],
  };

  @override
  void didUpdateWidget(DashboardMapPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.rides, widget.rides)) syncRides();
  }

  Future<void> loadRides() async {
    final map = controller;
    if (map == null) return;
    try {
      await map.addGeoJsonSource(source, rideGeoJson, promoteId: 'id');
      await map.addCircleLayer(
        source,
        'dashboard-ride-circles',
        const CircleLayerProperties(
          circleRadius: 8,
          circleColor: '#1262D0',
          circleStrokeColor: '#FFFFFF',
          circleStrokeWidth: 2,
        ),
      );
      if (!mounted) return;
      sourceReady = true;
      await syncRides();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> syncRides() async {
    final map = controller;
    if (!sourceReady || map == null) return;
    try {
      await map.setGeoJsonSource(source, rideGeoJson);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label =
        'Interactive dispatch map with ${widget.rides.length} live rides';
    if (!kIsWeb || failed) {
      return ColoredBox(
        color: context.adminColor(AdminColors.surface),
        child: Center(
          child: Semantics(
            label: label,
            child: Icon(
              failed ? Icons.map_outlined : Icons.location_on_outlined,
              color: context.adminColor(AdminColors.primary),
            ),
          ),
        ),
      );
    }

    return Semantics(
      label: label,
      child: MapLibreMap(
        styleString: _LiveMapScreenState.mapStyle,
        initialCameraPosition: const CameraPosition(
          target: LatLng(14.2094, 121.1647),
          zoom: 12.7,
        ),
        onMapCreated: (map) => controller = map,
        onStyleLoadedCallback: loadRides,
        compassEnabled: false,
        rotateGesturesEnabled: false,
        tiltGesturesEnabled: false,
        dragEnabled: dashboardMapGesturesEnabled,
        scrollGesturesEnabled: dashboardMapGesturesEnabled,
        zoomGesturesEnabled: dashboardMapGesturesEnabled,
      ),
    );
  }
}

class _RideCard extends StatelessWidget {
  const _RideCard({
    required this.ride,
    required this.selected,
    required this.onTap,
  });
  final Ride ride;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    label: '${ride.id}, ${ride.driver}, ${ride.status}',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? context.adminColor(AdminColors.primaryTint)
              : context.adminColor(AdminColors.background),
          border: Border.all(
            color: selected
                ? context.adminColor(AdminColors.primary)
                : context.adminColor(AdminColors.border),
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Container(
              width: 39,
              height: 39,
              decoration: BoxDecoration(
                color: selected
                    ? context.adminColor(AdminColors.primary)
                    : AdminColors.rail,
                borderRadius: BorderRadius.circular(11),
              ),
              child: const TricycleIcon(color: Colors.white, size: 21),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ride.driver,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${ride.id} · ${ride.toda}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Text(
              '${ride.updatedMinutes}m',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
  );
}

class _MapDetailRow extends StatelessWidget {
  const _MapDetailRow(this.icon, this.label);
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Icon(icon, size: 19, color: context.adminColor(AdminColors.muted)),
        const SizedBox(width: 9),
        Expanded(child: Text(label)),
      ],
    ),
  );
}
