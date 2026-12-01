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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Keeps every page alive, so a search survives a visit to another page.
      body: IndexedStack(
        index: _index,
        sizing: StackFit.expand,
        children: [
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
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) => setState(() => _index = index),
        indicatorColor: brandBlue,
        destinations: [
          _destination('Home', Icons.home_outlined, Icons.home),
          _destination('Favourites', Icons.favorite_border, Icons.favorite),
          _destination('Settings', Icons.settings_outlined, Icons.settings),
        ],
      ),
    );
  }
}
