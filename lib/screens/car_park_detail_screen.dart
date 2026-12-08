import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' as map;
import 'package:url_launcher/url_launcher.dart';

import '../brand.dart';
import '../format.dart';
import '../models/busy_times.dart';
import '../models/car_park.dart';
import '../nsw_time.dart';
import '../services/car_park_feed.dart';
import '../services/location_lookup.dart';
import '../services/location_service.dart';
import '../widgets/busy_bars.dart';
import '../widgets/car_park_card.dart';
import '../widgets/warnings.dart';
import 'settings_screen.dart' show feedbackEmail;

/// Shows [carPark] on a page of its own.
Future<void> showCarParkDetails(
  BuildContext context, {
  required CarParkFeed feed,
  required LocationLookup lookup,
  required CarPark carPark,
  LatLng? origin,
  Future<bool> Function(Uri link)? openLink,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CarParkDetailScreen(
        feed: feed,
        lookup: lookup,
        carPark: carPark,
        origin: origin,
        openLink: openLink,
      ),
    ),
  );
}

/// A car park in detail: where it is, how many spaces it has and how many are
/// free, when that was reported, how far away it is, and when it is busy.
class CarParkDetailScreen extends StatefulWidget {
  const CarParkDetailScreen({
    super.key,
    required this.feed,
    required this.lookup,
    required this.carPark,
    this.origin,
    this.openLink,
  });

  /// The data shared by the pages, which keeps busy times for a while.
  final CarParkFeed feed;

  /// Shared with the pages, so that only one request for the position is made.
  final LocationLookup lookup;
  final CarPark carPark;

  /// Where the user is, if already known. Otherwise it is looked up.
  final LatLng? origin;

  /// Opens a link, and says whether it could. Injectable for tests.
  final Future<bool> Function(Uri link)? openLink;

  @override
  State<CarParkDetailScreen> createState() => _CarParkDetailScreenState();
}

class _CarParkDetailScreenState extends State<CarParkDetailScreen> {
  /// Whether the choice of map app is on screen.
  bool _choosingMap = false;

  late Future<BusyTimes> _busyTimes;

  /// Whether the busy times could not be loaded, or have days missing, so that
  /// a refresh tries again.
  bool _busyTimesIncomplete = false;

  LatLng? _origin;
  String? _locationError;
  bool _locating = false;

  /// A refresh came while the position was being looked up: look again after.
  bool _locateAgain = false;

  /// The car park as last read: the one opened, until a refresh has newer data.
  CarPark get _carPark {
    final latest = widget.feed.lastData;
    if (latest != null) {
      for (final c in latest) {
        if (c.facilityId == widget.carPark.facilityId) return c;
      }
    }
    return widget.carPark;
  }

  /// A refresh, started anywhere, has begun or ended: shows its readings and
  /// whether it is under way.
  void _refreshChanged() {
    if (mounted) setState(() {});
  }

  /// Reads the car park again, and the position for the distance. A failure
  /// is reported by the main screen, which watches the feed.
  void _refresh() {
    widget.feed.refresh();
    // Not over a lookup that is still running, which would end the other's
    // wait too soon: the position is looked up again when it is done.
    if (_locating) {
      _locateAgain = true;
    } else {
      _locate(askPermission: false);
    }
    // The graphs too, if they could not be loaded in full. Otherwise they are
    // kept, as asking again would not change them.
    if (_busyTimesIncomplete) setState(_loadBusyTimes);
  }

  @override
  void dispose() {
    widget.feed.loading.removeListener(_refreshChanged);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _origin = widget.origin;
    // A refresh may have been started just before the page opened, and the
    // first request is made if there has been none.
    widget.feed.latest.ignore();
    widget.feed.loading.addListener(_refreshChanged);
    _loadBusyTimes();
    // A position is already known, but may be old; the one found is used when
    // it comes, and a failure then does not hide the known one.
    _locate(askPermission: false);
  }

  void _loadBusyTimes() {
    // A failure is shown by the FutureBuilder, which may not be listening yet.
    // Stopped if the page is left, so as not to spend requests on it.
    _busyTimesIncomplete = false;
    final times = widget.feed.busyTimes(_carPark, isCancelled: () => !mounted);
    _busyTimes = times;
    // Only the latest request says whether a refresh should ask again.
    times.then(
      (result) {
        if (identical(times, _busyTimes)) _busyTimesIncomplete = !result.complete;
      },
      onError: (_) {
        if (identical(times, _busyTimes)) _busyTimesIncomplete = true;
      },
    );
  }

  Future<void> _locate({required bool askPermission}) async {
    if (_carPark.latitude == null || _carPark.longitude == null) return;
    setState(() {
      _locating = true;
      _locationError = null;
    });
    final located = await widget.lookup.find(askPermission: askPermission);
    if (!mounted) return;
    setState(() {
      _locating = false;
      _origin = located.origin ?? _origin;
      _locationError = located.error;
    });
    if (_locateAgain) {
      _locateAgain = false;
      _locate(askPermission: false);
    }
  }

  /// Asks which app to use, then opens the car park's location in it.
  Future<void> _openInMaps() async {
    // One choice at a time, whatever the taps.
    if (_choosingMap) return;
    _choosingMap = true;
    final messenger = ScaffoldMessenger.of(context);
    final MapApp? app;
    try {
      app = await showModalBottomSheet<MapApp>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Open the car park in',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
              ),
              for (final app in MapApp.values)
                ListTile(
                  leading: Icon(app.icon),
                  title: Text(app.label),
                  onTap: () => Navigator.pop(context, app),
                ),
            ],
          ),
        ),
      );
    } finally {
      _choosingMap = false;
    }
    if (app == null || !mounted) return;
    // As it is now: a refresh may have come while the choice was being made.
    final c = _carPark;
    final lat = c.latitude;
    final lng = c.longitude;
    if (lat == null || lng == null) return;
    final link = app.link(lat, lng);
    var opened = false;
    try {
      opened = await (widget.openLink ?? (link) => launchUrl(link))(link);
    } catch (_) {
      // Handled below.
    }
    if (opened || !messenger.mounted) return;
    showWarning(messenger, WarningTopic.openingMap, 'Could not open the map.');
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = _carPark;
    final suburb = c.name.contains(c.suburb) ? null : c.suburb;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: brandBlue,
        foregroundColor: Colors.white,
        title: const Text('Car park details'),
      ),
      body: ListView(
        // The system's bottom inset too, which an explicit padding replaces.
        padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          c.name,
                          style: text.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (suburb != null) Text(suburb, style: text.titleMedium),
                      if (c.address.isNotEmpty)
                        Text(c.address, style: text.bodyMedium),
                    ],
                  ),
                ),
                // A live region, so that a screen reader says when it starts.
                Semantics(
                  liveRegion: true,
                  child: IconButton(
                    tooltip: widget.feed.loading.value ? 'Refreshing' : 'Refresh',
                    onPressed: widget.feed.loading.value ? null : _refresh,
                    icon: !widget.feed.loading.value
                        ? const Icon(Icons.refresh)
                        : const SizedBox.square(
                            dimension: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
          _MapView(carPark: c, onOpen: _openInMaps),
          _Spaces(carPark: c),
          ListTile(
            leading: const Icon(Icons.update),
            title: const Text('Last updated'),
            subtitle: Text(
              CarParkCard.updatedAt(context, c.messageDate) ?? 'Unknown',
            ),
          ),
          _DistanceTile(
            known: c.latitude != null && c.longitude != null,
            meters: _meters,
            locating: _locating,
            error: _locationError,
            onRetry: () => _locate(askPermission: true),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'When it is busy',
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          FutureBuilder<BusyTimes>(
            future: _busyTimes,
            builder: (context, snapshot) => switch (snapshot) {
              // First, as a retry keeps the earlier error until it has an answer.
              AsyncSnapshot(connectionState: ConnectionState.waiting) =>
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              AsyncSnapshot(hasData: true, :final data?) when data.hasData =>
                _BusyTimesView(times: data),
              AsyncSnapshot(hasData: true) ||
              AsyncSnapshot(hasError: true) => Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    const Text(
                      'Busy times are not available for this car park right now.',
                      textAlign: TextAlign.center,
                    ),
                    TextButton(
                      onPressed: () => setState(_loadBusyTimes),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
              _ => const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
            },
          ),
        ],
      ),
    );
  }

  /// Straight-line distance from the user, or null if it cannot be known.
  double? get _meters {
    final origin = _origin;
    final lat = _carPark.latitude;
    final lng = _carPark.longitude;
    if (origin == null || lat == null || lng == null) return null;
    return Geolocator.distanceBetween(origin.lat, origin.lng, lat, lng);
  }
}

/// The apps that "Directions" offers. Both are web links, which open the app
/// if it is installed and the website if not.
enum MapApp {
  google('Google Maps', Icons.map_outlined),
  waze('Waze', Icons.directions_car_outlined);

  const MapApp(this.label, this.icon);

  final String label;
  final IconData icon;

  /// Both show the car park, and neither starts a journey. The coordinates are
  /// written in full, as a very small one would otherwise print as "1.0e-7".
  Uri link(double lat, double lng) {
    final point = '${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';
    return switch (this) {
      google => Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': point,
      }),
      waze => Uri.https('waze.com', '/ul', {'ll': point}),
    };
  }
}

class _MapView extends StatefulWidget {
  const _MapView({required this.carPark, required this.onOpen});

  final CarPark carPark;
  final VoidCallback onOpen;

  @override
  State<_MapView> createState() => _MapViewState();
}

class _MapViewState extends State<_MapView> {
  CarPark get carPark => widget.carPark;
  VoidCallback get onOpen => widget.onOpen;

  // Made once for as long as the map is shown: a new provider on each rebuild
  // would reload the tiles. The tile layer disposes it, so it is not reused
  // after the map has gone (a car park that gains a location starts afresh).
  // OpenStreetMap asks for a User-Agent that says who is asking, and how to
  // reach them.
  NetworkTileProvider? _tiles;

  @override
  Widget build(BuildContext context) {
    final lat = carPark.latitude;
    final lng = carPark.longitude;
    if (lat == null || lng == null) {
      _tiles = null;
      return const ListTile(
        leading: Icon(Icons.location_off_outlined),
        title: Text('Map'),
        subtitle: Text('The location of this car park is not available.'),
      );
    }
    final point = map.LatLng(lat, lng);

    return Column(
      children: [
        SizedBox(
          height: 200,
          child: Semantics(
            label: 'Map showing where ${carPark.name} is',
            child: ExcludeSemantics(
              child: Stack(
                children: [
                  // Taps and drags go to the page, which scrolls.
                  IgnorePointer(
                    child: FlutterMap(
                      options: MapOptions(
                        initialCenter: point,
                        initialZoom: 15,
                        // The page scrolls; "Directions" is for exploring.
                        interactionOptions: const InteractionOptions(
                          flags: InteractiveFlag.none,
                        ),
                      ),
                      children: [
                        TileLayer(
                          urlTemplate:
                              'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          tileProvider: _tiles ??= NetworkTileProvider(
                            headers: {
                              'User-Agent': '$userAgentName ($feedbackEmail)',
                            },
                          ),
                        ),
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: point,
                              width: 40,
                              height: 40,
                              alignment: Alignment.topCenter,
                              child: Icon(
                                Icons.location_on,
                                size: 40,
                                color: Colors.red.shade700,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: ColoredBox(
                      color: Colors.white70,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        child: Text(
                          '© OpenStreetMap contributors',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: Colors.black87),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Space above and below, and the same 16 side gutter as the text under it.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: onOpen,
              style: FilledButton.styleFrom(
                backgroundColor: brandBlue,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.directions),
              label: const Text('Directions'),
            ),
          ),
        ),
      ],
    );
  }
}

class _Spaces extends StatelessWidget {
  const _Spaces({required this.carPark});

  final CarPark carPark;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = carPark;
    final available = c.available;
    final dark = Theme.brightnessOf(context) == Brightness.dark;
    final accent = CarParkCard.coloursFor(c.spaceLevel, dark: dark).$1;

    Widget stat(
      String value,
      String label, {
      Color? colour,
      bool big = false,
    }) => Expanded(
      flex: big ? 3 : 2,
      child: Semantics(
        container: true,
        label: '$label: $value',
        child: ExcludeSemantics(
          child: Column(
            children: [
              // Scaled down rather than broken across lines ("Unknown").
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: (big ? text.displayMedium : text.headlineSmall)
                      ?.copyWith(
                        color: colour,
                        fontWeight: big ? FontWeight.w800 : FontWeight.w600,
                      ),
                ),
              ),
              Text(
                label,
                style: big
                    ? text.titleMedium?.copyWith(fontWeight: FontWeight.w600)
                    : text.bodyMedium,
              ),
            ],
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        children: [
          Row(
            children: [
              stat(
                available == null ? 'Unknown' : '$available',
                'Available now',
                colour: accent,
                big: true,
              ),
              stat('${c.spots}', 'Total spaces'),
            ],
          ),
          const SizedBox(height: 12),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: available == null ? 0 : 1 - available / c.spots,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              color: accent,
              backgroundColor: dark
                  ? Theme.of(context).colorScheme.surfaceContainerHighest
                  : Colors.grey.shade300,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '* Estimated availability; may differ from actual parking.',
            style: text.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _DistanceTile extends StatelessWidget {
  const _DistanceTile({
    required this.known,
    required this.meters,
    required this.locating,
    required this.error,
    required this.onRetry,
  });

  /// Whether the car park has a location to measure to.
  final bool known;
  final double? meters;
  final bool locating;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final meters = this.meters;
    final subtitle = switch ((meters, locating, error)) {
      (final m?, _, _) => '${formatDistance(m)} from you (straight-line)',
      _ when !known => 'Not available, as the car park has no location.',
      (_, true, _) => 'Measuring distance…',
      (_, _, final e?) => e,
      _ => 'Not available.',
    };
    final canRetry = known && meters == null && !locating;

    return ListTile(
      leading: const Icon(Icons.near_me_outlined),
      title: const Text('Distance'),
      subtitle: Text(subtitle),
      trailing: canRetry
          ? TextButton(onPressed: onRetry, child: const Text('Retry'))
          : null,
    );
  }
}

class _BusyTimesView extends StatefulWidget {
  const _BusyTimesView({required this.times});

  final BusyTimes times;

  @override
  State<_BusyTimesView> createState() => _BusyTimesViewState();
}

class _BusyTimesViewState extends State<_BusyTimesView>
    with SingleTickerProviderStateMixin {
  static const _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static String _percent(double v) => '${(v * 100).round()}%';

  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    // Starts on today, in NSW.
    _tabs = TabController(
      length: 7,
      vsync: this,
      initialIndex: nswTime().weekday - DateTime.monday,
    )..addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final localizations = MaterialLocalizations.of(context);
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final day = _tabs.index;
    final today = nswTime().weekday - DateTime.monday;
    final values = widget.times.byWeekdayHour.length == 7
        ? widget.times.byWeekdayHour[day]
        : List<double?>.filled(24, null);

    String hour(int h) => localizations.formatTimeOfDay(
      TimeOfDay(hour: h, minute: 0),
      alwaysUse24HourFormat: use24,
    );

    final most = BusyTimes.busiest(values);
    final least = BusyTimes.quietest(values);
    final description = most == null || least == null
        ? 'No readings for ${_weekdays[day]}.'
        : 'Busy by time of day on ${_weekdays[day]}. '
              'Busiest around ${hour(most)}, about ${_percent(values[most]!)} full. '
              'Quietest around ${hour(least)}, about ${_percent(values[least]!)} full.';

    final hourLabels = [
      for (var h = 0; h < 24; h++)
        h % 6 != 0
            ? null
            : use24
            ? '${h.toString().padLeft(2, '0')}:00'
            : switch (h) {
                0 => '12am',
                12 => '12pm',
                _ => '${h % 12}${h < 12 ? 'am' : 'pm'}',
              },
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            for (var d = 0; d < 7; d++)
              Tab(
                // Today is marked, as it is the day the tabs open on.
                child: Semantics(
                  label: d == today ? '${_weekdays[d]}, today' : _weekdays[d],
                  excludeSemantics: true,
                  child: Text(
                    d == today
                        ? '${_weekdays[d].substring(0, 3)} •'
                        : _weekdays[d].substring(0, 3),
                  ),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: values.every((v) => v == null)
              ? Text(
                  'No readings for ${_weekdays[day]}.',
                  style: text.bodyMedium,
                )
              : BusyBars(
                  values: values,
                  labels: hourLabels,
                  description: description,
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'How full the car park was, hour by hour, on average, over the past '
            '7 days. Taller bars are fuller: green has plenty of space, orange '
            'is filling up and red is nearly full.',
            style: text.bodySmall,
          ),
        ),
      ],
    );
  }
}
