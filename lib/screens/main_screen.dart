import 'package:flutter/material.dart';

import '../brand.dart';
import 'car_park_screen.dart';
import 'coming_soon_screen.dart';

/// The app's pages, switched with a navigation bar at the bottom.
class MainScreen extends StatefulWidget {
  const MainScreen({super.key, this.home});

  /// Overridable for tests.
  final Widget? home;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _index = 0;

  /// Holds the scrolling of hidden pages, so that status bar taps and keyboard
  /// scrolling reach only the page on screen.
  final _hiddenScroll = ScrollController();

  @override
  void dispose() {
    _hiddenScroll.dispose();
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
      widget.home ?? const CarParkScreen(),
      const ComingSoonScreen(
        title: 'Favourites',
        icon: Icons.favorite_border,
        message: 'Saving favourite car parks is not available yet.',
      ),
      const ComingSoonScreen(
        title: 'Settings',
        icon: Icons.settings_outlined,
        message: 'There are no settings yet.',
      ),
    ];
    final screenScroll = PrimaryScrollController.of(context);

    // Back returns to Home before it leaves the app.
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show(0);
      },
      child: Scaffold(
        // Pop-ups such as search suggestions stop above the navigation bar.
        body: Overlay.wrap(
          // Keeps every page alive, so a search survives a visit to another page.
          child: IndexedStack(
            index: _index,
            sizing: StackFit.expand,
            children: [
              for (final (index, page) in pages.indexed)
                // Hidden pages do not animate.
                TickerMode(
                  enabled: index == _index,
                  // Swapping controllers keeps each page's scroll position.
                  child: PrimaryScrollController(
                    controller: index == _index ? screenScroll : _hiddenScroll,
                    child: page,
                  ),
                ),
            ],
          ),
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
