import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../brand.dart';
import '../format.dart';
import '../models/car_park.dart';
import '../services/car_park_api.dart';
import '../services/car_park_feed.dart';
import '../services/favourites.dart';
import '../services/location_lookup.dart';
import '../services/location_service.dart';
import '../services/route_service.dart';
import '../widgets/car_park_card.dart';
import '../widgets/car_park_map.dart';
import '../widgets/car_parks_view.dart';
import 'car_park_detail_screen.dart';
import '../widgets/park_and_ride_mate_logo.dart';
import '../widgets/sliding_pages.dart';

class CarParkScreen extends StatefulWidget {
  const CarParkScreen({
    super.key,
    this.api,
    this.feed,
    this.favourites,
    this.locationService,
    this.lookup,
    this.routeService,
    this.openLink,
  });

  /// Injectable for tests. Not used if there is a [feed].
  final CarParkApi? api;

  /// The car park data, if it is shared with other pages.
  final CarParkFeed? feed;

  /// If given, each card can be marked as a favourite.
  final Favourites? favourites;

  /// Injectable for tests.
  final LocationService? locationService;

  /// The position lookup shared with other pages. Without one, this page has its own.
  final LocationLookup? lookup;
  final RouteService? routeService;
  final Future<bool> Function(Uri link)? openLink;

  @override
  State<CarParkScreen> createState() => _CarParkScreenState();
}

class _CarParkScreenState extends State<CarParkScreen> {
  /// With no search, only car parks within this straight-line distance of the
  /// user are shown.
  static const _radiusKm = 20;

  /// The map starts closer in than the list reaches, to tell the car parks
  /// apart. Those farther out are there on zooming out.
  static const _mapRadiusKm = 10.0;

  late final CarParkFeed _feed = widget.feed ?? CarParkFeed(widget.api ?? CarParkApi());
  late final LocationLookup _lookup =
      widget.lookup ?? LocationLookup(widget.locationService ?? LocationService());
  // late final RouteService _routes = widget.routeService ?? RouteService();
  late Future<List<CarPark>> _future;

  /// Whether the car parks are shown on a map rather than as a list.
  bool _mapView = false;

  /// Holds the list's scrolling while the map hides it, so that status bar taps
  /// and keyboard scrolling do not move it.
  final _hiddenList = ScrollController();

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
    _feed.addListener(_showLatest);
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
    _hiddenList.dispose();
    _feed.removeListener(_showLatest);
    if (widget.feed == null) _feed.dispose();
    super.dispose();
  }

  /// Follows a refresh of the data, whichever page asked for it.
  void _showLatest() {
    setState(() {
      _future = _load()..ignore();
      // Another page's refresh must not interrupt the user with a prompt.
      _updateLocation(askPermission: false);
    });
  }

  /// A refresh or retry from this page.
  void _reload() {
    // First, so that this lookup is the one running and it may prompt.
    setState(() {
      _updateLocation();
    });
    _feed.refresh();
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
  Future<LocationResult> _locate(bool askPermission) =>
      _lookup.find(askPermission: askPermission);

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
    final request = _feed.latest;
    final carParks = await request;
    // Overtaken by a newer refresh, which has the say.
    if (!identical(request, _feed.latest)) return carParks;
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

  void _showDetails(CarPark carPark) {
    showCarParkDetails(
      context,
      feed: _feed,
      lookup: _lookup,
      carPark: carPark,
      origin: _origin,
      openLink: widget.openLink,
    );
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
        // Read as the app's name, not as "Park", "Ride" and "MATE" in pieces.
        title: Semantics(
          header: true,
          label: 'Park and Ride Mate',
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ParkAndRideMateLogo(),
              const SizedBox(width: 12),
              Flexible(
                // The app bar gives its title any height and clips what does
                // not fit, so large text must be scaled down here.
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: kToolbarHeight - 4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Builder(
                      builder: (context) {
                        // The pill grows with the text above it.
                        final pillHeight = MediaQuery.textScalerOf(context).scale(20);
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text.rich(
                              TextSpan(
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  height: 1.1,
                                ),
                                children: [
                                  TextSpan(text: 'Park'),
                                  TextSpan(text: '&', style: TextStyle(color: brandAccent)),
                                  TextSpan(text: 'Ride'),
                                ],
                              ),
                            ),
                            const SizedBox(height: 3),
                            // The MATE pill cut from the Park&Ride Mate picture, as
                            // on Settings, and centred under the name as it is there.
                            Image.asset(
                              'assets/images/park_and_ride_mate_pill.png',
                              key: const ValueKey('mate-pill'),
                              height: pillHeight,
                              width: pillHeight * 249 / 82,
                              filterQuality: FilterQuality.medium,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
        ],
      ),
      body: CarParksView(
        feed: _feed,
        future: _future,
        onRetry: _reload,
        builder: _buildContent,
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
    final byNearness = carParks.toList()
      ..sort((a, b) {
        final byDistance = _metersTo(a).compareTo(_metersTo(b));
        return byDistance != 0 ? byDistance : a.name.compareTo(b.name);
      });
    final visible = byNearness
        .where((c) => search == null
            ? _metersTo(c) <= _radiusKm * 1000
            : _matches(c, search))
        .toList();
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
    // Plainly "within 20 km" when the position is current; the old one is said.
    final from = stale ? ' of your last known location' : '';
    final nearby = switch (visible.length) {
      0 => 'No car parks within $_radiusKm km$from. '
          'Search for a suburb or car park to see others.',
      1 => '1 car park within $_radiusKm km$from',
      final count => '$count car parks within $_radiusKm km$from',
    };
    // Only shown while nothing is searched for.
    final summary = _origin == null
        ? '$_locationError Search for a suburb or car park to see availability.'
        : stale
            ? '$_locationError $nearby'
            : nearby;

    final travelInfo = _TravelInfo(
      progress: progress,
      travel: _travel,
      summary: summary,
      note: stale ? '$_locationError Distance is from your last known location.' : null,
      // Only the location is retried, so the search box stays in place.
      onRetry: _locationError != null ? () => setState(() { _updateLocation(); }) : null,
    );
    // The button that swaps the list and the map sits opposite, when there is
    // something to put on a map. With nothing, the list is shown.
    // The map marks every car park, not only those listed.
    final mappable = carParks.any((c) => c.latitude != null && c.longitude != null);
    // Forgotten, so that the map does not come back unasked.
    if (!mappable) _mapView = false;
    final showMap = _mapView;
    final info = !mappable
        ? travelInfo
        : Row(
            children: [
              Expanded(child: travelInfo),
              Padding(
                // The same space below as the text, so that they line up.
                padding: const EdgeInsets.only(right: 8, bottom: 12),
                child: IconButton(
                  tooltip: showMap ? 'List view' : 'Map view',
                  icon: Icon(
                    showMap ? Icons.list : Icons.map_outlined,
                    color: brandBlueOn(context),
                  ),
                  onPressed: () => setState(() => _mapView = !showMap),
                ),
              ),
            ],
          );
    const disclaimer = EstimateDisclaimer();

    return LayoutBuilder(
      builder: (context, constraints) {
        // When height is short (keyboard open, landscape or large text), only
        // the search box stays put and everything else scrolls.
        final compact = isShortPage(context, constraints);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: compact ? 8 : 16),
              child: _SearchField(
                names: names,
                selected: search,
                hintText: 'Search',
                onChanged: _select,
              ),
            ),
            if (!compact) info,
            Expanded(
              // Keeps the scroll position when the widgets around it come and go.
              key: const ValueKey('results'),
              // The list keeps its place while the map is shown.
              child: IndexedStack(
                index: showMap ? 1 : 0,
                sizing: StackFit.expand,
                children: [
                  PrimaryScrollController(
                    controller: showMap ? _hiddenList : PrimaryScrollController.of(context),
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
                              child: CarParkCard(
                                carPark: carPark,
                                favourites: widget.favourites,
                                onTap: () => _showDetails(carPark),
                              ),
                            ),
                          if (compact) disclaimer,
                        ],
                      ),
                    ),
                  ),
                  if (!showMap)
                    const SizedBox.shrink()
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // On a short page these scroll apart from the map,
                        // which takes drags for itself.
                        if (compact)
                          ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.3),
                            child: SingleChildScrollView(
                              primary: false,
                              child: Column(children: [info, disclaimer]),
                            ),
                          ),
                        Expanded(
                          // Kept as the page turns compact or back.
                          key: const ValueKey('map'),
                          child: CarParkMap(
                            // A new search starts the map afresh.
                            key: ValueKey(search),
                            carParks: byNearness,
                            startOn: search == null ? null : visible,
                            origin: _origin,
                            // A search may be far away, and is shown close up.
                            radiusKm: search == null ? _mapRadiusKm : null,
                            favourites: widget.favourites,
                            onOpen: _showDetails,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            if (!compact) disclaimer,
          ],
        );
      },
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

        final field = _WhenHidden(
          // Leaving the page abandons a half-typed search, however it is done.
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
        return _FollowChanges(
          controller: controller,
          selected: selected,
          names: names,
          child: field,
        );
      },
    );
    final media = MediaQuery.of(context);
    return MediaQuery(
      // Restoring the text of a hidden page must not announce search results.
      data: media.copyWith(
        supportsAnnounce: media.supportsAnnounce && PageShown.of(context),
      ),
      child: autocomplete,
    );
  }
}

/// Brings the search box up to date when a refresh drops the search or changes
/// the names that can be searched.
class _FollowChanges extends StatefulWidget {
  const _FollowChanges({
    required this.controller,
    required this.selected,
    required this.names,
    required this.child,
  });

  final TextEditingController controller;
  final String? selected;
  final List<String> names;
  final Widget child;

  @override
  State<_FollowChanges> createState() => _FollowChangesState();
}

class _FollowChangesState extends State<_FollowChanges> {
  @override
  void didUpdateWidget(_FollowChanges oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A search made in the box has already changed its text, unlike one that
    // was changed from outside.
    final replaced = oldWidget.selected != widget.selected &&
        widget.controller.text == oldWidget.selected;
    final renamed = !listEquals(oldWidget.names, widget.names);
    if (!replaced && !renamed) return;
    // After the build, as changing the text rebuilds the suggestions.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = widget.controller;
      if (replaced) controller.text = widget.selected ?? '';
      if (renamed) {
        // Suggestions are only worked out again when the text changes.
        final value = controller.value;
        controller.text = '${value.text} ';
        controller.value = value;
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
    if (!PageShown.of(context)) {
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
                child: Text('${formatDistance(t.meters)} (straight-line)', style: style),
              ),
              // Text('${formatDistance(t.meters)}  ·  ~${_duration(t.seconds)}', style: style),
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
