import 'package:flutter/material.dart';

import '../brand.dart';
import '../services/car_park_api.dart';
import '../services/car_park_feed.dart';
import '../services/favourites.dart';
import '../services/location_lookup.dart';
import '../services/location_service.dart';
import '../services/theme_setting.dart';
import '../widgets/sliding_pages.dart';
import '../widgets/warnings.dart';
import 'car_park_screen.dart';
import 'favourites_screen.dart';
import 'settings_screen.dart';

/// The app's pages, switched with a navigation bar at the bottom.
class MainScreen extends StatefulWidget {
  const MainScreen({
    super.key,
    this.api,
    this.locationService,
    this.openLink,
    required this.themeSetting,
  });

  /// The choice of light, dark or the phone's mode, which the app applies.
  final ThemeSetting themeSetting;

  /// Injectable for tests.
  final CarParkApi? api;
  final LocationService? locationService;
  final Future<bool> Function(Uri link)? openLink;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _index = 0;

  /// Holds the scrolling of hidden pages, so that status bar taps and keyboard
  /// scrolling reach only the page on screen.
  final _hiddenScroll = ScrollController();

  late final _feed = CarParkFeed(widget.api ?? CarParkApi());
  final _favourites = Favourites();
  late final _lookup = LocationLookup(widget.locationService ?? LocationService());

  @override
  void initState() {
    super.initState();
    _favourites.load();
    _feed.addListener(_watchRefresh);
  }

  /// Warns if a refresh fails while the pages carry on showing earlier data.
  void _watchRefresh() {
    final messenger = ScaffoldMessenger.of(context);
    withdrawWarning(messenger, WarningTopic.refresh);
    final request = _feed.latest;
    request.then(
      (_) {},
      onError: (_) {
        // With no earlier data, the pages explain the failure themselves.
        if (!mounted || !identical(request, _feed.latest) || _feed.lastData == null) {
          return;
        }
        showWarning(
          messenger,
          WarningTopic.refresh,
          'Could not refresh. Showing the last readings.',
          onRetry: _feed.refresh,
        );
      },
    );
  }

  @override
  void dispose() {
    _hiddenScroll.dispose();
    _feed.dispose();
    _favourites.dispose();
    super.dispose();
  }

  static NavigationDestination _destination(
    String label,
    IconData icon,
    IconData selectedIcon,
  ) =>
      NavigationDestination(
        icon: Icon(icon),
        selectedIcon: Icon(selectedIcon, color: Colors.white),
        label: label,
      );

  void _show(int index) => setState(() => _index = index);

  @override
  Widget build(BuildContext context) {
    final pages = [
      CarParkScreen(
        feed: _feed,
        favourites: _favourites,
        lookup: _lookup,
        openLink: widget.openLink,
      ),
      FavouritesScreen(
        feed: _feed,
        favourites: _favourites,
        lookup: _lookup,
        openLink: widget.openLink,
      ),
      SettingsScreen(themeSetting: widget.themeSetting, openLink: widget.openLink),
    ];
    final screenScroll = PrimaryScrollController.of(context);

    // Back returns to Home before it leaves the app.
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show(0);
      },
      child: Scaffold(
        // Keeps every page alive, so a search survives a visit to another page.
        body: SlidingPages(
          index: _index,
          children: [
            for (final (index, page) in pages.indexed)
              // Swapping controllers keeps each page's scroll position.
              PrimaryScrollController(
                controller: index == _index ? screenScroll : _hiddenScroll,
                // Pop-ups such as search suggestions and dragged cards stay
                // above the navigation bar, and move and hide with their page.
                child: Overlay.wrap(child: page),
              ),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: _show,
          indicatorColor: brandBlue,
          destinations: [
            _destination('Home', Icons.home_outlined, Icons.home),
            _destination('Favourites', Icons.favorite_border, Icons.favorite),
            _destination('Settings', Icons.settings_outlined, Icons.settings),
          ],
        ),
      ),
    );
  }
}
