import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../brand.dart';
import '../models/car_park.dart';
import '../services/car_park_api.dart';
import '../services/location_service.dart';
import '../services/route_service.dart';

class CarParkScreen extends StatefulWidget {
  const CarParkScreen({super.key, this.api, this.locationService, this.routeService});

  /// Injectable for tests.
  final CarParkApi? api;
  final LocationService? locationService;
  final RouteService? routeService;

  @override
  State<CarParkScreen> createState() => _CarParkScreenState();
}

class _CarParkScreenState extends State<CarParkScreen> {
  /// With no search, only car parks within this straight-line distance of the
  /// user are shown.
  static const _radiusKm = 20;

  late final CarParkApi _api = widget.api ?? CarParkApi();
  late final LocationService _location = widget.locationService ?? LocationService();
  // late final RouteService _routes = widget.routeService ?? RouteService();
  late Future<List<CarPark>> _future;

  /// The suburb or car park name searched for, if any.
  String? _search;
  Future<TravelEstimate>? _travel;

  /// The car parks last fetched.
  List<CarPark> _carParks = const [];

  /// The user's last known position, or null if it has never been found.
  /// [_locationError] says why the latest attempt failed, if it did.
  LatLng? _origin;
  String? _locationError;

  /// Whether the position is being looked up.
  bool _locating = false;

  /// Looks the position up again when the app returns to the screen, as the
  /// user may have moved or changed their location settings.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Started separately so that searching need not wait for the location.
    // A failure is shown by the FutureBuilder, which may not be listening yet.
    _future = _load()..ignore();
    _updateLocation();
    // Not onResume, which also follows the closing of a permission prompt.
    _lifecycle = AppLifecycleListener(
      onShow: () => setState(() {
        _updateLocation(askPermission: false);
      }),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _future = _load()..ignore();
      _updateLocation();
    });
  }

  /// Straight-line distance from the user, or infinity if either position is
  /// unknown.
  double _metersTo(CarPark carPark) {
    final origin = _origin;
    final lat = carPark.latitude;
    final lng = carPark.longitude;
    if (origin == null || lat == null || lng == null) return double.infinity;
    return Geolocator.distanceBetween(origin.lat, origin.lng, lat, lng);
  }

  static bool _matches(CarPark carPark, String search) =>
      carPark.suburb == search || carPark.name == search;

  /// The phone's position, or why it is not available. Never throws.
  Future<({LatLng? origin, String? error})> _locate(bool askPermission) async {
    try {
      final origin = await _location.current(askPermission: askPermission);
      return (origin: origin, error: null);
    } on LocationException catch (e) {
      return (origin: null, error: e.message);
    } catch (_) {
      return (origin: null, error: 'Could not find your location.');
    }
  }

  /// Only a launch, refresh or retry may [askPermission]; automatic updates
  /// must not interrupt the user with a prompt.
  Future<void> _updateLocation({bool askPermission = true}) async {
    // One request at a time: a second permission request would fail.
    if (_locating) return;
    _locating = true;
    final located = await _locate(askPermission);
    if (!mounted) return;
    setState(() {
      _locating = false;
      // A failed attempt leaves the last known position in use.
      _origin = located.origin ?? _origin;
      _locationError = located.error;
      _measure();
    });
  }

  /// Every car park, whether or not the location is known yet.
  Future<List<CarPark>> _load() async {
    final carParks = await _api.fetchAll();
    _carParks = carParks;
    // Keep the search only if it still matches.
    final search = _search;
    if (search != null && !carParks.any((c) => _matches(c, search))) {
      _search = null;
    }
    _measure();
    return carParks;
  }

  /// Measures the distance to the car parks searched for, once that is possible.
  void _measure() {
    final search = _search;
    final waiting = _origin == null && _locating;
    // A failure is shown by _TravelInfo, which listens from the next frame.
    _travel = search == null || waiting ? null : (_estimateTravel(search)..ignore());
  }

  void _select(String? search) {
    // Re-picking the same search keeps the existing distance.
    if (search == _search) return;
    setState(() {
      _search = search;
      // The user may have moved since the position was last found.
      if (search != null) _updateLocation(askPermission: false);
      _measure();
    });
  }

  /// Travel from the user's location to the centre of the car parks found.
  Future<TravelEstimate> _estimateTravel(String search) async {
    final origin = _origin;
    if (origin == null) {
      throw LocationException('Distance unavailable. $_locationError');
    }
    final points = _carParks
        .where((c) => _matches(c, search) && c.latitude != null && c.longitude != null)
        .toList();
    if (points.isEmpty) {
      throw LocationException('No coordinates available for $search.');
    }
    final destination = (
      lat: points.map((c) => c.latitude!).reduce((a, b) => a + b) / points.length,
      lng: points.map((c) => c.longitude!).reduce((a, b) => a + b) / points.length,
    );
    // TODO: travel-time estimate disabled for now; re-enable to get the driving
    // route distance and time from the routing service.
    // return _routes.estimate(origin, destination);
    final meters = Geolocator.distanceBetween(
      origin.lat,
      origin.lng,
      destination.lat,
      destination.lng,
    );
    return TravelEstimate(meters: meters, seconds: 0, isRoute: false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: brandBlue,
        foregroundColor: Colors.white,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(3),
          child: ColoredBox(color: brandAccent, child: SizedBox(height: 3, width: double.infinity)),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _ParkAndRideLogo(),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                      children: const [
                        TextSpan(text: 'Park'),
                        TextSpan(text: '&', style: TextStyle(color: brandAccent)),
                        TextSpan(text: 'Ride'),
                      ],
                    ),
                  ),
                  Text(
                    'AVAILABILITY',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 2,
                      fontWeight: FontWeight.w500,
                      color: Colors.white.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
        ],
      ),
      body: FutureBuilder<List<CarPark>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _MessageView(message: '${snapshot.error}', onRetry: _reload);
          }
          return _buildContent(snapshot.requireData);
        },
      ),
    );
  }

  Widget _buildContent(List<CarPark> carParks) {
    // Every suburb and car park can be searched, however far away.
    final names = {
      for (final c in carParks) ...[c.suburb, c.name],
    }.toList()
      ..sort();
    final search = _search;
    // Nearest first, or by name while the location is unknown.
    final visible = carParks
        .where((c) => search == null
            ? _metersTo(c) <= _radiusKm * 1000
            : _matches(c, search))
        .toList()
      ..sort((a, b) {
        final byDistance = _metersTo(a).compareTo(_metersTo(b));
        return byDistance != 0 ? byDistance : a.name.compareTo(b.name);
      });
    // A refresh carries on with the last position, so only a first or repeated
    // attempt is announced.
    final finding = _origin == null && _locating;
    final progress = !finding
        ? null
        : search == null
            ? 'Finding your location… You can search while you wait.'
            : 'Finding your location…';
    // Set when the latest attempt failed but an earlier position is in use.
    final stale = _origin != null && _locationError != null;
    final from = stale ? 'your last known location' : 'you';
    final nearby = switch (visible.length) {
      0 => 'No car parks within $_radiusKm km of $from. '
          'Search for a suburb or car park to see others.',
      1 => '1 car park within $_radiusKm km of $from',
      final count => '$count car parks within $_radiusKm km of $from',
    };
    // Only shown while nothing is searched for.
    final summary = _origin == null
        ? '$_locationError Search for a suburb or car park to see availability.'
        : stale
            ? '$_locationError $nearby'
            : nearby;

    final info = _TravelInfo(
      progress: progress,
      travel: _travel,
      summary: summary,
      note: stale ? '$_locationError Distance is from your last known location.' : null,
      // Only the location is retried, so the search box stays in place.
      onRetry: _locationError != null ? () => setState(() { _updateLocation(); }) : null,
    );
    const disclaimer = Padding(
      padding: EdgeInsets.all(12),
      child: Text(
        '* Estimated availability; may differ from actual parking.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // When height is short (keyboard open, landscape or large text), only
        // the search box stays put and everything else scrolls.
        final textScale = MediaQuery.textScalerOf(context).scale(10) / 10;
        final compact = constraints.maxHeight < 400 * textScale;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: compact ? 8 : 16),
              child: _SearchField(
                names: names,
                selected: search,
                hintText: 'Search suburb',
                onChanged: _select,
              ),
            ),
            if (!compact) info,
            Expanded(
              // Keeps the scroll position when the widgets around it come and go.
              key: const ValueKey('results'),
              child: RefreshIndicator(
                onRefresh: () async {
                  _reload();
                  // A failure is shown by the FutureBuilder.
                  await _future.then<void>((_) {}, onError: (_) {});
                },
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (compact) info,
                    for (final carPark in visible)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: _CarParkCard(carPark: carPark),
                      ),
                    if (compact) disclaimer,
                  ],
                ),
              ),
            ),
            if (!compact) disclaimer,
          ],
        );
      },
    );
  }
}

/// White "P" tile with an amber train, drawn from built-in icons.
class _ParkAndRideLogo extends StatelessWidget {
  const _ParkAndRideLogo();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.local_parking, color: brandBlue, size: 30),
          Positioned(
            right: 2,
            bottom: 2,
            child: Icon(Icons.train, color: brandAccent, size: 15),
          ),
        ],
      ),
    );
  }
}

/// Search box that suggests suburbs and car parks matching the letters typed.
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.names,
    required this.selected,
    required this.hintText,
    required this.onChanged,
  });

  /// Every searchable suburb and car park name, in display order.
  final List<String> names;

  /// The name being shown, or null when there is no search.
  final String? selected;

  final String hintText;

  /// Called with the picked name, or null when the search is cleared.
  final ValueChanged<String?> onChanged;

  /// Names starting with [text], followed by those with a later word that does
  /// (so "hills" finds "Seven Hills"). Ignores case.
  Iterable<String> _suggestions(String text) {
    final query = text.trim().toLowerCase();
    if (query.isEmpty) return names;
    final first = <String>[];
    final later = <String>[];
    for (final name in names) {
      final lower = name.toLowerCase();
      if (lower.startsWith(query)) {
        first.add(name);
      } else if (lower.contains(' $query') || lower.contains('($query')) {
        later.add(name);
      }
    }
    return [...first, ...later];
  }

  @override
  Widget build(BuildContext context) {
    final autocomplete = Autocomplete<String>(
      initialValue: TextEditingValue(text: selected ?? ''),
      optionsMaxHeight: 300,
      optionsBuilder: (value) => _suggestions(value.text),
      onSelected: (name) {
        // Close the keyboard so the results are visible.
        FocusManager.instance.primaryFocus?.unfocus();
        onChanged(name);
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        // Puts the box back in step with the results being shown.
        void restore() => controller.text = selected ?? '';

        // Leaving the page abandons a half-typed search, however it is done.
        return _WhenHidden(
          onHidden: restore,
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            textInputAction: TextInputAction.search,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Suburb or car park',
              hintText: selected ?? hintText,
              floatingLabelBehavior: FloatingLabelBehavior.always,
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) => value.text.isEmpty && selected == null
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          controller.clear();
                          focusNode.requestFocus();
                          onChanged(null);
                        },
                      ),
              ),
            ),
            // Empty the box for a new search, which also offers every name.
            onTap: () {
              if (controller.text == selected) controller.clear();
            },
            onChanged: (text) {
              if (text.trim().isEmpty) onChanged(null);
            },
            // Picks the highlighted (by default the first) suggestion.
            onSubmitted: (text) {
              if (text.trim().isEmpty || _suggestions(text).isEmpty) {
                restore();
              } else {
                onFieldSubmitted();
              }
            },
            onTapOutside: (_) {
              restore();
              focusNode.unfocus();
            },
          ),
        );
      },
    );
    final media = MediaQuery.of(context);
    return MediaQuery(
      // Restoring the text of a hidden page must not announce search results.
      data: media.copyWith(
        supportsAnnounce: media.supportsAnnounce && Visibility.of(context),
      ),
      child: autocomplete,
    );
  }
}

/// Calls [onHidden] after the page containing it is switched away from.
class _WhenHidden extends StatefulWidget {
  const _WhenHidden({required this.onHidden, required this.child});

  final VoidCallback onHidden;
  final Widget child;

  @override
  State<_WhenHidden> createState() => _WhenHiddenState();
}

class _WhenHiddenState extends State<_WhenHidden> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!Visibility.of(context)) {
      // After the build, as changing the text rebuilds the suggestions.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onHidden();
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _TravelInfo extends StatelessWidget {
  const _TravelInfo({
    required this.progress,
    required this.travel,
    required this.summary,
    this.note,
    this.onRetry,
  });

  /// If given, shown beside a spinner in place of everything else.
  final String? progress;

  /// Distance to the car parks searched for, or null when there is no search.
  final Future<TravelEstimate>? travel;

  /// Shown when there is no [travel].
  final String summary;

  /// A caveat shown below the distance.
  final String? note;

  /// If given, offers to try the location again.
  final VoidCallback? onRetry;

  static String _distance(double meters) =>
      meters < 1000 ? '${meters.round()} m' : '${(meters / 1000).toStringAsFixed(1)} km';

  // static String _duration(double seconds) {
  //   final minutes = (seconds / 60).ceil();
  //   if (minutes < 60) return '$minutes min';
  //   return '${minutes ~/ 60} h ${minutes % 60} min';
  // }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    Widget wrap(Widget child) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: child,
        );

    Widget busy(String message) => wrap(Row(children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: style)),
        ]));

    if (progress case final progress?) return busy(progress);

    // The message or distance, followed by the offer to try again.
    Widget withRetry(List<Widget> children) => wrap(Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ...children,
            if (onRetry != null)
              TextButton(onPressed: onRetry, child: const Text('Try location again')),
          ],
        ));

    if (travel == null) return withRetry([Text(summary, style: style)]);

    return FutureBuilder<TravelEstimate>(
      future: travel,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return busy('Measuring distance…');
        }
        if (snapshot.hasError) {
          return withRetry([Text('${snapshot.error}', style: style)]);
        }
        final t = snapshot.requireData;
        return withRetry([
            Row(children: [
              const Icon(Icons.place, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text('${_distance(t.meters)} (straight-line)', style: style),
              ),
              // Text('${_distance(t.meters)}  ·  ~${_duration(t.seconds)}', style: style),
            ]),
            if (note case final note?) Text(note, style: style),
            // if (!t.isRoute)
            //   Text(
            //     'Straight-line estimate at 40 km/h (route unavailable).',
            //     style: Theme.of(context).textTheme.bodySmall,
            //   ),
        ]);
      },
    );
  }
}

class _CarParkCard extends StatelessWidget {
  const _CarParkCard({required this.carPark});

  final CarPark carPark;

  /// "Updated 6:06 PM", with the date too if the reading is not from today.
  static String? _updated(BuildContext context, String? messageDate) {
    final date = DateTime.tryParse(messageDate ?? '');
    if (date == null) return null;
    final localizations = MaterialLocalizations.of(context);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return DateUtils.isSameDay(date, DateTime.now())
        ? 'Updated $time'
        : 'Updated ${localizations.formatShortMonthDay(date)}, $time';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = carPark;
    // One colour band for the count, bar and chip. The accent is used for the
    // count and bar; the chip's text and background are paired for contrast.
    final (accent, foreground, background) = switch (c.spaceLevel) {
      SpaceLevel.plenty => (
          Colors.green.shade800,
          Colors.green.shade900,
          Colors.green.shade100,
        ),
      SpaceLevel.limited => (
          Colors.orange.shade900,
          const Color(0xFF7A3E00),
          Colors.orange.shade100,
        ),
      SpaceLevel.scarce => (
          Colors.red.shade800,
          Colors.red.shade900,
          Colors.red.shade100,
        ),
      SpaceLevel.unknown => (
          Colors.grey.shade700,
          Colors.grey.shade900,
          Colors.grey.shade300,
        ),
    };
    // The red band tells a full car park apart from an almost full one.
    final (label, icon) = switch (c.spaceLevel) {
      SpaceLevel.plenty => ('Available', Icons.check_circle),
      SpaceLevel.limited => ('Filling Up', Icons.timelapse),
      SpaceLevel.scarce when c.availability == Availability.full => ('Full', Icons.cancel),
      SpaceLevel.scarce => ('Almost Full', Icons.warning_rounded),
      SpaceLevel.unknown => ('No Data', Icons.help),
    };
    // Names such as "Hills Showground" do not say which suburb they are in.
    final suburb = c.name.contains(c.suburb) ? null : c.suburb;
    final updated = _updated(context, c.messageDate);
    final available = c.available;
    // With large text there is no room for the count beside the name.
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(c.name, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (suburb != null) Text(suburb, style: text.bodySmall),
        const SizedBox(height: 8),
        _StatusChip(
          label: label,
          icon: icon,
          foreground: foreground,
          background: background,
        ),
      ],
    );
    Widget count(CrossAxisAlignment alignment) => Column(
          crossAxisAlignment: alignment,
          children: [
            Text(
              available == null ? '–' : '$available',
              style: text.headlineLarge?.copyWith(
                color: accent,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              available == null ? '${c.spots} spaces' : 'of ${c.spots} free',
              style: text.bodySmall,
            ),
          ],
        );

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      // Screen readers announce the card as a single sentence.
      child: Semantics(
        label: [
          c.name,
          ?suburb,
          available == null
              ? '${c.spots} spaces, availability unknown'
              : '$available of ${c.spots} spaces available',
          label,
          ?updated,
        ].join(', '),
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (stacked) ...[
                details,
                const SizedBox(height: 8),
                count(CrossAxisAlignment.start),
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: details),
                    const SizedBox(width: 12),
                    count(CrossAxisAlignment.end),
                  ],
                ),
              const SizedBox(height: 12),
              // How full the car park is.
              LinearProgressIndicator(
                // Empty, not animating, when there is nothing to show.
                value: available == null ? 0 : 1 - available / c.spots,
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
                color: accent,
                backgroundColor: Colors.grey.shade300,
              ),
              if (updated != null) ...[
                const SizedBox(height: 8),
                Text(updated, style: text.bodySmall),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.icon,
    required this.foreground,
    required this.background,
  });

  final String label;
  final IconData icon;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: foreground),
          const SizedBox(width: 4),
          Flexible(
            child: Text(label, style: TextStyle(color: foreground, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

/// A centred message, such as an error, with a button to try again.
class _MessageView extends StatelessWidget {
  const _MessageView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      // Scrolls if large text or a short screen leaves too little height.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
