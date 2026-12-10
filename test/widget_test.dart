import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart' as geo;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:park_and_ride_mate/brand.dart';
import 'package:park_and_ride_mate/main.dart';
import 'package:park_and_ride_mate/format.dart';
import 'package:park_and_ride_mate/models/busy_times.dart';
import 'package:park_and_ride_mate/models/car_park.dart';
import 'package:park_and_ride_mate/nsw_time.dart';
import 'package:park_and_ride_mate/screens/car_park_detail_screen.dart' show MapApp;
import 'package:park_and_ride_mate/screens/car_park_screen.dart';
import 'package:park_and_ride_mate/screens/main_screen.dart';
import 'package:park_and_ride_mate/screens/settings_screen.dart';
import 'package:park_and_ride_mate/services/car_park_api.dart';
import 'package:park_and_ride_mate/services/car_park_feed.dart';
import 'package:park_and_ride_mate/services/history_store.dart';
import 'package:park_and_ride_mate/services/location_lookup.dart';
import 'package:park_and_ride_mate/services/location_service.dart';
import 'package:park_and_ride_mate/services/route_service.dart';
import 'package:park_and_ride_mate/services/theme_setting.dart';
import 'package:park_and_ride_mate/widgets/busy_bars.dart';
import 'package:park_and_ride_mate/widgets/car_park_card.dart';
import 'package:park_and_ride_mate/widgets/car_park_map.dart';
import 'package:park_and_ride_mate/widgets/park_and_ride_mate_logo.dart';
import 'package:park_and_ride_mate/widgets/park_and_ride_mate_tile.dart';
import 'package:park_and_ride_mate/widgets/sliding_pages.dart';

/// Defaults to coordinates about 14.5 km from where [_FakeLocation] starts.
Map<String, dynamic> _facility(
  String id,
  String name,
  String suburb,
  String spots,
  String total, {
  String latitude = ' -33.7',
  String longitude = '150.9',
}) => {
      'facility_id': id,
      'facility_name': 'Park&Ride - $name',
      'spots': spots,
      'location': {'suburb': suburb, 'address': 'x', 'latitude': latitude, 'longitude': longitude},
      'occupancy': {'total': total},
      'MessageDate': '2024-11-25T11:08:35',
    };

class _FakeLocation extends LocationService {
  LatLng position = (lat: -33.8, lng: 151.0);

  /// Thrown instead of returning [position].
  LocationException? error;

  /// Whether each request so far was allowed to prompt for permission.
  final prompts = <bool>[];

  @override
  Future<LatLng> current({bool askPermission = true}) async {
    prompts.add(askPermission);
    if (error case final error?) throw error;
    return position;
  }
}

/// Stays pending until the test completes it.
class _SlowLocation extends LocationService {
  var _answer = Completer<LatLng>();
  int requests = 0;

  @override
  Future<LatLng> current({bool askPermission = true}) {
    requests++;
    return _answer.future;
  }

  Future<void> succeed(WidgetTester tester) async {
    _answer.complete((lat: -33.8, lng: 151.0));
    _answer = Completer();
    await tester.pumpAndSettle();
  }

  Future<void> fail(WidgetTester tester) async {
    _answer.completeError(LocationException('Location permission was denied.'));
    _answer = Completer();
    await tester.pumpAndSettle();
  }
}

class _BrokenLocation extends LocationService {
  @override
  Future<LatLng> current({bool askPermission = true}) async =>
      throw StateError('plugin failure');
}

class _FakeRoutes extends RouteService {
  @override
  Future<TravelEstimate> estimate(LatLng from, LatLng to) async =>
      const TravelEstimate(meters: 12300, seconds: 1080, isRoute: true);
}

/// Device storage that can be made to fail.
final class _FlakyStorage extends InMemorySharedPreferencesAsync {
  _FlakyStorage() : super.empty();

  bool failReads = false;
  bool failWrites = false;

  /// While set, reads wait for it.
  Completer<void>? holdReads;
  int reads = 0;

  @override
  Future<List<String>?> getStringList(String key, SharedPreferencesOptions options) async {
    reads++;
    if (failReads) throw PlatformException(code: 'read');
    final value = await super.getStringList(key, options);
    final copy = value == null ? null : [...value];
    await holdReads?.future;
    return copy;
  }

  @override
  Future<bool> setStringList(
    String key,
    List<String> value,
    SharedPreferencesOptions options,
  ) async {
    if (failWrites) throw PlatformException(code: 'write');
    return super.setStringList(key, value, options);
  }

  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) async {
    if (failReads) throw PlatformException(code: 'read');
    return super.getString(key, options);
  }

  @override
  Future<bool> setString(String key, String value, SharedPreferencesOptions options) async {
    if (failWrites) throw PlatformException(code: 'write');
    return super.setString(key, value, options);
  }
}

/// The search box's suggestion list.
final _suggestionList = find.byType(AutocompleteHighlightedOption);

Finder _suggestion(String suburb) =>
    find.descendant(of: _suggestionList, matching: find.text(suburb));

Future<void> _pumpScreen(
  WidgetTester tester,
  List<Map<String, dynamic>> facilities, {
  LocationService? location,
  bool settle = true,
}) async {
  final client = MockClient((request) async {
    expect(request.url.path, '/v1/carpark/full-list');
    return http.Response(jsonEncode(facilities), 200);
  });
  await tester.pumpWidget(MaterialApp(
    home: CarParkScreen(
      api: CarParkApi(client: client),
      locationService: location ?? _FakeLocation(),
      routeService: _FakeRoutes(),
    ),
  ));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await _pumpFrames(tester);
  }
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The whole app, navigation bar included.
Future<void> _pumpMain(
  WidgetTester tester,
  List<Map<String, dynamic>> facilities, {
  LocationService? location,
  bool settle = true,
}) async {
  final client = MockClient((request) async => http.Response(jsonEncode(facilities), 200));
  await tester.pumpWidget(MaterialApp(
    home: MainScreen(
      themeSetting: ThemeSetting(),
      api: CarParkApi(client: client),
      locationService: location ?? _FakeLocation(),
    ),
  ));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await _pumpFrames(tester);
  }
}

Future<void> _open(WidgetTester tester, String page) async {
  await tester.tap(find.widgetWithText(NavigationDestination, page));
  await tester.pumpAndSettle();
}

int _selectedPage(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

Future<void> _pick(WidgetTester tester, String suburb) async {
  await tester.tap(find.byType(TextField));
  await tester.enterText(find.byType(TextField), suburb.substring(0, 3));
  await tester.pumpAndSettle();
  await tester.tap(_suggestion(suburb));
  await tester.pumpAndSettle();
}

/// The app's blue as 0xRRGGBB, as [_Picture.rgbAt] reads it.
final _brandRgb = brandBlue.toARGB32() & 0xFFFFFF;

/// A picture from the bundle, decoded so its pixels can be read. Call
/// [_Picture.load] inside `tester.runAsync`.
class _Picture {
  _Picture._(this.width, this.height, this._bytes);

  final int width;
  final int height;
  final ByteData _bytes;

  static Future<_Picture> load(String asset) async {
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final image = (await codec.getNextFrame()).image;
    return _Picture._(image.width, image.height, (await image.toByteData())!);
  }

  /// The colour at [x], [y] as 0xRRGGBB, without alpha.
  int rgbAt(int x, int y) {
    final i = (y * width + x) * 4;
    return (_bytes.getUint8(i) << 16) | (_bytes.getUint8(i + 1) << 8) | _bytes.getUint8(i + 2);
  }
}

void main() {
  /// Stands in for the device's storage, which starts empty for each test.
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    PackageInfo.setMockInitialValues(
      appName: appName,
      packageName: 'com.parkandridemate.parkandridemateapplication',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  test('availability follows TfNSW formula and thresholds', () {
    CarPark make(String spots, String total) =>
        CarPark.fromJson(_facility('1', 'A', 'S', spots, total));

    expect(make('100', '40').available, 60);
    expect(make('100', '40').availability, Availability.available);
    expect(make('100', '95').availability, Availability.almostFull);
    expect(make('100', '100').availability, Availability.full);
    expect(make('100', '130').available, 0);

    for (final unreadable in ['', 'null', 'n/a']) {
      expect(make('100', unreadable).available, isNull);
      expect(make('100', unreadable).availability, Availability.unknown);
      expect(make('100', unreadable).spaceLevel, SpaceLevel.unknown);
    }
  });

  testWidgets('cards run from nearest to farthest, also after moving', (tester) async {
    // Tall enough for all four cards to be built at once.
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final location = _FakeLocation()..position = (lat: -33.80, lng: 151.0);
    await _pumpScreen(
      tester,
      [
        // Listed out of order, with names that sort differently from distance.
        _facility('1', 'Apple', 'Apple', '100', '1', latitude: '-33.70', longitude: '151.0'),
        _facility('2', 'Cherry', 'Cherry', '100', '1', latitude: '-33.79', longitude: '151.0'),
        _facility('3', 'Banana P1', 'Banana', '100', '1', latitude: '-33.75', longitude: '151.0'),
        _facility('4', 'Banana P2', 'Banana', '100', '1', latitude: '-33.74', longitude: '151.0'),
      ],
      location: location,
    );

    List<String> topToBottom(List<String> names) =>
        names..sort((a, b) {
          double y(String name) => tester.getTopLeft(find.widgetWithText(Card, name)).dy;
          return y(a).compareTo(y(b));
        });
    const all = ['Apple', 'Banana P1', 'Banana P2', 'Cherry'];

    expect(topToBottom([...all]), ['Cherry', 'Banana P1', 'Banana P2', 'Apple']);

    location.position = (lat: -33.69, lng: 151.0);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(topToBottom([...all]), ['Apple', 'Banana P2', 'Banana P1', 'Cherry']);

    // A single suburb is ordered the same way.
    await _pick(tester, 'Banana');
    expect(topToBottom(['Banana P1', 'Banana P2']), ['Banana P2', 'Banana P1']);
  });

  testWidgets('count, bar and chip share the band for the share of free spaces', (tester) async {
    final green = (Colors.green.shade800, Colors.green.shade100);
    final orange = (Colors.orange.shade900, Colors.orange.shade100);
    final red = (Colors.red.shade800, Colors.red.shade100);
    // Spaces occupied out of 200, and what is expected for the spaces left.
    final cases = {
      0: ('Available', green), // 200 free
      99: ('Available', green), // 101 free
      100: ('Filling Up', orange), // 100 free: exactly half
      180: ('Filling Up', orange), // 20 free: exactly 10%
      181: ('Almost Full', red), // 19 free
      199: ('Almost Full', red), // 1 free
      200: ('Full', red), // none free
    };

    for (final MapEntry(key: occupied, value: (label, (accent, tint))) in cases.entries) {
      await tester.pumpWidget(const SizedBox());
      await _pumpScreen(tester, [
        _facility('1', 'Hornsby', 'Hornsby', '200', '$occupied'),
      ]);
      final reason = '${200 - occupied} free';

      final count = tester.widget<Text>(find.text('${200 - occupied}'));
      expect(count.style?.color, accent, reason: reason);
      final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
      expect(bar.color, accent, reason: reason);
      final chip = tester.widget<Container>(
        find.ancestor(of: find.text(label), matching: find.byType(Container)).first,
      );
      expect((chip.decoration! as BoxDecoration).color, tint, reason: reason);
    }
  });

  testWidgets('search box suggests suburbs and tidies up the typed text', (tester) async {
    await _pumpScreen(tester, [
      _facility('1', 'Seven Hills', 'Seven Hills', '100', '1'),
      _facility('2', 'Hornsby', 'Hornsby', '100', '2'),
      _facility('3', 'Schofields', 'Schofields', '100', '3'),
    ]);

    const summary = '3 car parks within 20 km';
    final field = find.byType(TextField);
    String text() => tester.widget<TextField>(field).controller!.text;

    Future<void> type(String value) async {
      await tester.enterText(field, value);
      await tester.pumpAndSettle();
    }

    // Tapping the empty box offers every suburb.
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(_suggestion('Hornsby'), findsOneWidget);
    expect(_suggestion('Schofields'), findsOneWidget);
    expect(_suggestion('Seven Hills'), findsOneWidget);

    // Start-of-name matches come before later-word matches; case is ignored.
    await type('H');
    expect(_suggestion('Schofields'), findsNothing);
    expect(
      tester.getTopLeft(_suggestion('Hornsby')).dy,
      lessThan(tester.getTopLeft(_suggestion('Seven Hills')).dy),
    );

    await type('zzz');
    expect(_suggestionList, findsNothing);

    // Submitting picks the first suggestion.
    await type('sev');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(text(), 'Seven Hills');
    expect(_suggestionList, findsNothing);
    expect(find.text('99'), findsOneWidget);
    expect(find.text('98'), findsNothing);

    Future<void> tapField() async {
      await tester.tap(field);
      await tester.pumpAndSettle();
    }

    Future<void> tapOutside() async {
      await tester.tapAt(const Offset(10, 590));
      await tester.pumpAndSettle();
    }

    // Tapping the box again empties it and offers every suburb.
    await tapField();
    expect(text(), isEmpty);
    expect(_suggestion('Hornsby'), findsOneWidget);
    expect(_suggestion('Schofields'), findsOneWidget);
    expect(find.text('98'), findsNothing);

    // The suburb already shown can be picked again.
    await tester.tap(_suggestion('Seven Hills'));
    await tester.pumpAndSettle();
    expect(text(), 'Seven Hills');
    expect(_suggestionList, findsNothing);

    // Leaving a half-typed search restores the suburb being shown.
    await tapField();
    await type('Hor');
    await tapOutside();
    expect(text(), 'Seven Hills');
    expect(_suggestionList, findsNothing);

    // So does submitting a search with no matches.
    await tapField();
    await type('zzz');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(text(), 'Seven Hills');

    // Clearing shows all suburbs again, even from an emptied box.
    await tapField();
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(text(), isEmpty);
    expect(find.text('98'), findsOneWidget);
    expect(find.text(summary), findsOneWidget);

    // So does erasing the text by hand, and a suburb can be picked again.
    await type('Seven');
    await tester.tap(_suggestion('Seven Hills'));
    await tester.pumpAndSettle();
    expect(find.text('98'), findsNothing);
    await tapField();
    await type('H');
    await type('');
    expect(find.text(summary), findsOneWidget);
  });

  testWidgets('searching filters the cards', (tester) async {
    await _pumpScreen(tester, [
      _facility('1', 'Tallawong P1', 'Tallawong', '121', '21'),
      _facility('2', 'Tallawong P2', 'Tallawong', '455', '30'),
      _facility('3', 'Hornsby', 'Hornsby', '145', '145'),
    ]);

    expect(find.byType(Card), findsNWidgets(3));
    expect(find.text('Tallawong P1'), findsOneWidget);
    expect(find.text('Tallawong P2'), findsOneWidget);
    expect(find.text('Hornsby'), findsOneWidget);

    await _pick(tester, 'Tallawong');
    expect(find.byType(Card), findsNWidgets(2));
    expect(find.text('Hornsby'), findsNothing);
    expect(find.textContaining('km (straight-line)'), findsOneWidget);

    await _pick(tester, 'Hornsby');
    expect(find.byType(Card), findsOneWidget);
    expect(find.text('Full'), findsOneWidget);
    // Travel-time estimate is disabled for now.
    expect(find.textContaining('min'), findsNothing);
  });

  testWidgets('a card shows the spaces, status and age of the reading', (tester) async {
    // 11:13:35 in New South Wales, in daylight time.
    CarParkCard.clock = () => DateTime.utc(2024, 11, 25, 0, 13, 35);
    addTearDown(() => CarParkCard.clock = DateTime.now);
    await _pumpScreen(tester, [
      _facility('1', 'Hills Showground', 'Castle Hill', '100', '95'),
    ]);

    expect(find.text('Hills Showground'), findsOneWidget);
    expect(find.text('Castle Hill'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('of 100 free'), findsOneWidget);
    expect(find.text('Almost Full'), findsOneWidget);
    expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
    expect(find.text('Updated 5 minutes ago'), findsOneWidget);
    expect(
      tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value,
      closeTo(0.95, 0.001),
    );
    expect(
      find.bySemanticsLabel(RegExp(
        'Hills Showground, Castle Hill, 5 of 100 spaces available, '
        'Almost Full, Updated 5 minutes ago',
      )),
      findsOneWidget,
    );
  });

  testWidgets('the search box says just "Search", and the summary does not say "of you"',
      (tester) async {
    await _pumpScreen(tester, [
      _facility('1', 'Hornsby', 'Hornsby', '100', '1'),
    ]);
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Search suburb'), findsNothing);
    expect(find.text('1 car park within 20 km'), findsOneWidget);
    expect(find.textContaining('of you'), findsNothing);
  });

  group('the Home title', () {
    final facility = _facility('1', 'Hornsby', 'Hornsby', '100', '1');
    Finder wordmark() => find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText() == 'Park&Ride',
        );

    testWidgets('has the picture to the left of its texts, over the MATE pill', (tester) async {
      await _pumpScreen(tester, [facility]);
      final picture = find.byType(ParkAndRideMateLogo);
      final pill = find.byKey(const ValueKey('mate-pill'));
      expect(picture, findsOneWidget);
      expect(wordmark(), findsOneWidget);
      expect(tester.takeException(), isNull);
      final image = tester.widget<Image>(find.descendant(of: picture, matching: find.byType(Image)));
      expect((image.image as AssetImage).assetName, 'assets/images/park_and_ride_mate_icon.png');
      expect(find.text('AVAILABILITY'), findsNothing);

      // To the left of both, with the pill centred under the name.
      expect(tester.getTopRight(picture).dx, lessThan(tester.getTopLeft(wordmark()).dx));
      expect(tester.getTopRight(picture).dx, lessThan(tester.getTopLeft(pill).dx));
      expect(tester.getCenter(pill).dx, moreOrLessEquals(tester.getCenter(wordmark()).dx, epsilon: 1));
      expect(tester.getTopLeft(pill).dy, greaterThanOrEqualTo(tester.getBottomLeft(wordmark()).dy - 1));
      // Level with the two texts together.
      final textsCentre = (tester.getTopLeft(wordmark()).dy + tester.getBottomLeft(pill).dy) / 2;
      expect(tester.getCenter(picture).dy, closeTo(textsCentre, 3));
    });

    testWidgets("has the picture's own MATE pill", (tester) async {
      await _pumpScreen(tester, [facility]);
      final pill = tester.widget<Image>(find.byKey(const ValueKey('mate-pill')));
      expect((pill.image as AssetImage).assetName, 'assets/images/park_and_ride_mate_pill.png');

      await tester.runAsync(() async {
        final image = await _Picture.load('assets/images/park_and_ride_mate_pill.png');
        // The shape the title gives it.
        expect((image.width, image.height), (249, 82));
        // Enough for a 3x screen at the largest title text.
        expect(image.height, greaterThanOrEqualTo(80));
      });
    });

    testWidgets('is read as one name, with the search box saying what it searches',
        (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpScreen(tester, [facility]);
      expect(find.bySemanticsLabel('Park and Ride Mate'), findsOneWidget);
      // Not in pieces.
      expect(find.bySemanticsLabel('MATE'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Suburb or car park')), findsWidgets);
      handle.dispose();
    });

    for (final scale in [1.5, 2.0, 3.0]) {
      testWidgets('fits the app bar at text size ${scale}x', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await _pumpScreen(tester, [facility]);
        expect(tester.takeException(), isNull);
        final bar = tester.getRect(find.byType(AppBar));
        // The toolbar ends above the 3 px amber line, and clips what overflows.
        final toolbarBottom = bar.bottom - 3;
        expect(tester.getRect(find.byKey(const ValueKey('mate-pill'))).bottom,
            lessThanOrEqualTo(toolbarBottom));
        expect(tester.getRect(wordmark()).top,
            greaterThanOrEqualTo(toolbarBottom - kToolbarHeight));
        expect(tester.getRect(find.byType(ParkAndRideMateLogo)).top,
            greaterThanOrEqualTo(bar.top));
      });
    }

    testWidgets('has a picture whose background is exactly the app bar blue', (tester) async {
      await tester.runAsync(() async {
        final image = await _Picture.load('assets/images/park_and_ride_mate_icon.png');
        // The edges, which are all background, so the picture leaves no box.
        for (final (x, y) in [
          (0, 0),
          (image.width - 1, 0),
          (0, image.height - 1),
          (image.width - 1, image.height - 1),
          (image.width ~/ 2, 0),
          (0, image.height ~/ 2),
        ]) {
          expect(image.rgbAt(x, y), _brandRgb, reason: 'at $x,$y');
        }
      });
    });
  });

  test('the age of a reading is in minutes, then hours, then days', () {
    String? ago(Duration age) => CarParkCard.updatedAgo(
          '2024-11-25T11:00:00',
          DateTime.utc(2024, 11, 25).add(age),
        );
    expect(ago(const Duration(minutes: -2)), 'just now');
    expect(ago(const Duration(seconds: 59)), 'just now');
    expect(ago(const Duration(minutes: 1)), '1 minute ago');
    expect(ago(const Duration(minutes: 59)), '59 minutes ago');
    expect(ago(const Duration(hours: 1)), '1 hour ago');
    expect(ago(const Duration(hours: 23)), '23 hours ago');
    expect(ago(const Duration(days: 1)), '1 day ago');
    expect(ago(const Duration(days: 3)), '3 days ago');
    expect(ago(const Duration(minutes: -6)), isNull);
    expect(CarParkCard.updatedAgo(null, DateTime.utc(2024)), isNull);
    expect(CarParkCard.updatedAgo('x', DateTime.utc(2024)), isNull);
  });

  test('the age of a reading allows for daylight saving and ignores a zone', () {
    // Clocks skip from 2 am to 3 am on 4 October 2026.
    expect(
      CarParkCard.updatedAgo('2026-10-04T01:58:00', DateTime.utc(2026, 10, 3, 16, 1)),
      '3 minutes ago',
    );
    // They repeat 2 am to 3 am on 5 April 2026: first 15:00 UTC, then 16:00.
    expect(
      CarParkCard.updatedAgo('2026-04-05T02:10:00', DateTime.utc(2026, 4, 4, 15, 15)),
      '5 minutes ago',
    );
    expect(
      CarParkCard.updatedAgo('2026-04-05T02:10:00', DateTime.utc(2026, 4, 4, 16, 15)),
      '5 minutes ago',
    );
    expect(
      CarParkCard.updatedAgo('2024-11-25T11:00:00+11:00', DateTime.utc(2024, 11, 25, 0, 5)),
      '5 minutes ago',
    );
  });

  testWidgets("a card gives the time when the phone's clock is far behind", (tester) async {
    CarParkCard.clock = () => DateTime.utc(2024, 11, 24);
    addTearDown(() => CarParkCard.clock = DateTime.now);
    await _pumpScreen(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);

    expect(find.text('Updated Nov 25, 11:08 AM'), findsOneWidget);
  });

  testWidgets('the details of a reading from today show the time only', (tester) async {
    final now = nswTime();
    final today = DateTime(now.year, now.month, now.day, 18, 6);
    await _pumpScreen(tester, [
      _facility('1', 'Hornsby', 'Hornsby', '100', '1')
        ..['MessageDate'] = today.toIso8601String(),
    ]);
    await tester.tap(find.text('Hornsby').first);
    await tester.pumpAndSettle();

    expect(find.text('Last updated'), findsOneWidget);
    expect(find.text('6:06 PM'), findsOneWidget);
  });

  testWidgets("a card's age moves on while it is on screen", (tester) async {
    var now = DateTime.utc(2024, 11, 25, 0, 10);
    CarParkCard.clock = () => now;
    addTearDown(() => CarParkCard.clock = DateTime.now);
    await _pumpScreen(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);
    expect(find.text('Updated 1 minute ago'), findsOneWidget);

    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 15));

    expect(find.text('Updated 2 minutes ago'), findsOneWidget);
  });

  testWidgets('the map button swaps the list for a map of every car park', (tester) async {
    await _pumpScreen(tester, [
      _facility('1', 'Hornsby', 'Hornsby', '100', '1'),
      _facility('2', 'Far Away', 'Newcastle', '100', '1', latitude: '-32.93', longitude: '151.78'),
    ]);

    await tester.tap(find.byTooltip('Map view'));
    await tester.pumpAndSettle();

    // Still on Home, with the search box and footnote.
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.text('1 car park within 20 km'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining('Estimated availability'), findsOneWidget);
    expect(find.byTooltip('Map view'), findsNothing);
    expect(find.bySemanticsLabel('Hornsby, 99 of 100 spaces available'), findsOneWidget);
    // The far one is marked too, out of view until the map is moved.
    expect(
      tester.widget<CarParkMap>(find.byType(CarParkMap)).carParks.map((c) => c.name),
      ['Hornsby', 'Far Away'],
    );
    expect(find.byType(CarParkCard), findsNothing);

    await tester.tap(find.text('99'));
    // The map waits to see whether this is the first of a double tap.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(CarParkCard), findsOneWidget);

    await tester.tap(find.byType(CarParkCard));
    await tester.pumpAndSettle();
    expect(find.text('Car park details'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();
    expect(find.byType(FlutterMap), findsNothing);
    expect(find.byType(CarParkCard), findsOneWidget);
    expect(find.byTooltip('Map view'), findsOneWidget);
  });

  testWidgets('the map starts on the 10 km around the user', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpScreen(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);

    await tester.tap(find.byTooltip('Map view'));
    await tester.pumpAndSettle();

    final camera = MapCamera.of(tester.element(find.byType(MarkerLayer)));
    // The map is taller than wide, so the circle spans its width.
    final bounds = camera.visibleBounds;
    final across = const geo.Distance().as(
      geo.LengthUnit.Kilometer,
      geo.LatLng(camera.center.latitude, bounds.west),
      geo.LatLng(camera.center.latitude, bounds.east),
    );
    expect(across, inInclusiveRange(20, 25));
  });

  testWidgets('the map is placed again when it changes size, as the keyboard closes', (tester) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpScreen(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);
    await tester.tap(find.byTooltip('Map view'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();

    final camera = MapCamera.of(tester.element(find.byType(MarkerLayer)));
    final across = const geo.Distance().as(
      geo.LengthUnit.Kilometer,
      geo.LatLng(camera.center.latitude, camera.visibleBounds.west),
      geo.LatLng(camera.center.latitude, camera.visibleBounds.east),
    );
    expect(across, inInclusiveRange(20, 25));
  });

  testWidgets('the map follows the user to a new place', (tester) async {
    Widget map(double lat) => MaterialApp(
          home: Scaffold(
            body: CarParkMap(
              carParks: const [],
              origin: (lat: lat, lng: 150.9),
              radiusKm: 20,
              onOpen: (_) {},
            ),
          ),
        );
    double centre() => MapCamera.of(tester.element(find.byType(MarkerLayer))).center.latitude;
    await tester.pumpWidget(map(-33.7));
    await tester.pumpAndSettle();
    expect(centre(), closeTo(-33.7, 0.01));

    await tester.pumpWidget(map(-33.4));
    await tester.pumpAndSettle();

    expect(centre(), closeTo(-33.4, 0.01));
  });

  CarPark mapped(String id, {double? lat, int occupied = 1}) => CarPark(
        facilityId: id,
        name: 'Car park $id',
        suburb: 'Suburb',
        address: '',
        spots: 100,
        occupied: occupied,
        latitude: lat,
        longitude: lat == null ? null : 150.9,
      );

  Widget mapOf(List<CarPark> carParks, {List<CarPark>? startOn, LatLng? origin, double? radiusKm}) =>
      MaterialApp(
        home: Scaffold(
          body: CarParkMap(
            carParks: carParks,
            startOn: startOn,
            origin: origin,
            radiusKm: radiusKm,
            onOpen: (_) {},
          ),
        ),
      );

  MapCamera mapCamera(WidgetTester tester) =>
      MapCamera.of(tester.element(find.byType(MarkerLayer)));

  testWidgets('a car park searched for is drawn over a nearer neighbour', (tester) async {
    final near = mapped('1', lat: -33.7);
    final searched = mapped('2', lat: -33.7, occupied: 2);
    await tester.pumpWidget(mapOf([near, searched], startOn: [searched]));
    await tester.pumpAndSettle();

    await tester.tap(find.text('98'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(tester.widget<CarParkCard>(find.byType(CarParkCard)).carPark.facilityId, '2');
  });

  testWidgets('a first position leaves a map already in use where it is', (tester) async {
    final carParks = [mapped('1', lat: -33.7)];
    await tester.pumpWidget(mapOf(carParks, radiusKm: 10));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(FlutterMap), const Offset(150, 100));
    await tester.pumpAndSettle();
    final before = mapCamera(tester).center;

    await tester.pumpWidget(mapOf(carParks, radiusKm: 10, origin: (lat: -33.0, lng: 151.5)));
    await tester.pumpAndSettle();

    expect(mapCamera(tester).center, before);
  });

  testWidgets('a first position places a map not yet used', (tester) async {
    final carParks = [mapped('1', lat: -33.7)];
    await tester.pumpWidget(mapOf(carParks, radiusKm: 10));
    await tester.pumpAndSettle();

    await tester.pumpWidget(mapOf(carParks, radiusKm: 10, origin: (lat: -33.0, lng: 151.5)));
    await tester.pumpAndSettle();

    expect(mapCamera(tester).center.latitude, closeTo(-33.0, 0.01));
  });

  testWidgets('the map starts on all car parks if none searched for has a position', (tester) async {
    final nowhere = mapped('2');
    await tester.pumpWidget(mapOf([mapped('1', lat: -33.7), nowhere], startOn: [nowhere]));
    await tester.pumpAndSettle();

    expect(mapCamera(tester).center.latitude, closeTo(-33.7, 0.01));
  });

  testWidgets('a tapped mark stays in view as its card opens', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    CarPark carPark(String id, double lat, int occupied) => CarPark(
          facilityId: id,
          name: 'Car park $id',
          suburb: 'Suburb',
          address: '',
          spots: 100,
          occupied: occupied,
          latitude: lat,
          longitude: 150.9,
        );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CarParkMap(
          carParks: [carPark('1', -33.6, 1), carPark('2', -33.8, 2)],
          onOpen: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // The southern one, at the bottom of the map.
    await tester.tap(find.text('98'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final mark = tester.getCenter(find.bySemanticsLabel('Car park 2, 98 of 100 spaces available'));
    expect(mark.dy, lessThan(tester.getTopLeft(find.byType(CarParkCard)).dy - 20));
  });

  testWidgets('the list does not take page scrolling while the map hides it', (tester) async {
    await _pumpScreen(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);
    final page = PrimaryScrollController.of(tester.element(find.byType(CarParkScreen)));
    expect(page.hasClients, isTrue);

    await tester.tap(find.byTooltip('Map view'));
    await tester.pumpAndSettle();
    expect(page.hasClients, isFalse);

    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();
    expect(page.hasClients, isTrue);
  });

  test('the numbers on the map marks are legible', () {
    for (final level in SpaceLevel.values) {
      final light = CarParkMap.markColour(level).computeLuminance();
      expect((1.05) / (light + 0.05), greaterThanOrEqualTo(4.5), reason: '$level');
    }
  });

  testWidgets('the map view fits a short page with large text', (tester) async {
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await _pumpScreen(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);

    await tester.ensureVisible(find.byTooltip('Map view'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Map view'));
    await tester.pumpAndSettle();

    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.byTooltip('List view'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the map is offered with no car parks nearby', (tester) async {
    await _pumpScreen(tester, [
      _facility('1', 'Far Away', 'Newcastle', '100', '1', latitude: '-32.93', longitude: '151.78'),
    ]);

    await tester.tap(find.byTooltip('Map view'));
    await tester.pumpAndSettle();

    expect(tester.widget<CarParkMap>(find.byType(CarParkMap)).carParks, hasLength(1));
  });

  testWidgets('cards fit a narrow screen with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    await _pumpScreen(tester, [
      _facility('1', 'Campbelltown Farrow Rd (north)', 'Campbelltown', '1684', '1'),
    ]);

    expect(find.text('Campbelltown Farrow Rd (north)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows car parks within 20 km, but searches every suburb', (tester) async {
    await _pumpScreen(tester, [
      // 0.17 degrees of latitude is about 18.9 km; 0.19 is about 21.1 km.
      _facility('1', 'Inside', 'Inside', '100', '1', latitude: '-33.63', longitude: '151.0'),
      _facility('2', 'Outside', 'Outside', '100', '1', latitude: '-33.61', longitude: '151.0'),
      _facility('3', 'Nowhere', 'Nowhere', '100', '1', latitude: '', longitude: ''),
    ]);
    const summary = '1 car park within 20 km';

    expect(find.byType(Card), findsOneWidget);
    expect(find.widgetWithText(Card, 'Inside'), findsOneWidget);
    expect(find.text(summary), findsOneWidget);

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(_suggestion('Inside'), findsOneWidget);
    expect(_suggestion('Outside'), findsOneWidget);
    expect(_suggestion('Nowhere'), findsOneWidget);

    await _pick(tester, 'Outside');
    expect(find.byType(Card), findsOneWidget);
    expect(find.widgetWithText(Card, 'Outside'), findsOneWidget);
    expect(find.textContaining('21.2 km'), findsOneWidget);

    await _pick(tester, 'Nowhere');
    expect(find.widgetWithText(Card, 'Nowhere'), findsOneWidget);
    expect(find.text('No coordinates available for Nowhere.'), findsOneWidget);

    // Clearing the search goes back to the nearby car parks.
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.byType(Card), findsOneWidget);
    expect(find.widgetWithText(Card, 'Inside'), findsOneWidget);
    expect(find.text(summary), findsOneWidget);
  });

  testWidgets('can still search when no car park is within 20 km', (tester) async {
    await _pumpScreen(tester, [
      _facility('1', 'Kiama', 'Kiama', '42', '6', latitude: '-34.67', longitude: '150.85'),
    ]);

    expect(find.textContaining('No car parks within 20 km.'), findsOneWidget);
    expect(find.byType(Card), findsNothing);

    await _pick(tester, 'Kiama');
    expect(find.byType(Card), findsOneWidget);
    expect(find.textContaining('km (straight-line)'), findsOneWidget);
  });

  testWidgets('search finds car park names as well as suburbs', (tester) async {
    await _pumpScreen(tester, [
      _facility('1', 'Hills Showground', 'Castle Hill', '100', '1'),
      _facility('2', 'Penrith (at-grade)', 'Penrith', '100', '2'),
      _facility('3', 'Penrith (multi-level)', 'Penrith', '100', '3'),
      _facility('4', 'Hornsby', 'Hornsby', '100', '4'),
    ]);
    final field = find.byType(TextField);

    Future<void> search(String typed, String suggestion) async {
      await tester.tap(field);
      await tester.enterText(field, typed);
      await tester.pumpAndSettle();
      await tester.tap(_suggestion(suggestion));
      await tester.pumpAndSettle();
    }

    await search('showg', 'Hills Showground');
    expect(find.byType(Card), findsOneWidget);
    expect(find.widgetWithText(Card, 'Hills Showground'), findsOneWidget);
    expect(find.textContaining('km (straight-line)'), findsOneWidget);

    await search('castle', 'Castle Hill');
    expect(find.widgetWithText(Card, 'Hills Showground'), findsOneWidget);

    // A word in brackets can be searched, and picks out one car park.
    await search('multi', 'Penrith (multi-level)');
    expect(find.byType(Card), findsOneWidget);
    expect(find.text('97'), findsOneWidget);

    // The suburb still finds all of its car parks.
    await search('Penr', 'Penrith');
    expect(find.byType(Card), findsNWidgets(2));

    // A name shared by a suburb and its car park is offered once.
    await tester.tap(field);
    await tester.enterText(field, 'Horn');
    await tester.pumpAndSettle();
    expect(_suggestion('Hornsby'), findsOneWidget);
  });

  testWidgets('search works without a location, which can be retried', (tester) async {
    final location = _FakeLocation()
      ..error = LocationException('Location permission was denied.');
    await _pumpScreen(
      tester,
      [
        _facility('1', 'Hornsby', 'Hornsby', '100', '1'),
        _facility('2', 'Hills Showground', 'Castle Hill', '100', '2'),
      ],
      location: location,
    );
    const summary = 'Location permission was denied. '
        'Search for a suburb or car park to see availability.';

    expect(find.text(summary), findsOneWidget);
    expect(find.byType(Card), findsNothing);

    await _pick(tester, 'Hills Showground');
    expect(find.byType(Card), findsOneWidget);
    expect(find.text('98'), findsOneWidget);
    expect(
      find.text('Distance unavailable. Location permission was denied.'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text(summary), findsOneWidget);
    // Close the suggestions, which cover the button.
    await tester.tapAt(const Offset(10, 590));
    await tester.pumpAndSettle();

    location.error = null;
    await tester.tap(find.text('Try location again'));
    await tester.pumpAndSettle();
    expect(find.byType(Card), findsNWidgets(2));
    expect(find.text('Try location again'), findsNothing);
  });

  testWidgets('an unexpected location failure still allows searching', (tester) async {
    await _pumpScreen(
      tester,
      [_facility('1', 'Hornsby', 'Hornsby', '100', '1')],
      location: _BrokenLocation(),
    );

    expect(find.textContaining('Could not find your location.'), findsOneWidget);
    await _pick(tester, 'Hornsby');
    expect(find.byType(Card), findsOneWidget);
  });

  testWidgets('typing carries on undisturbed while the location arrives', (tester) async {
    final location = _SlowLocation();
    await _pumpScreen(
      tester,
      [
        _facility('1', 'Hornsby', 'Hornsby', '100', '1'),
        _facility('2', 'Kiama', 'Kiama', '42', '6', latitude: '-34.67', longitude: '150.85'),
      ],
      location: location,
      settle: false,
    );
    const progress = 'Finding your location… You can search while you wait.';
    final field = find.byType(TextField);

    expect(find.text(progress), findsOneWidget);
    expect(find.byType(Card), findsNothing);

    await tester.tap(field);
    await tester.enterText(field, 'Ki');
    await _pumpFrames(tester);
    expect(_suggestion('Kiama'), findsOneWidget);

    await location.succeed(tester);
    final box = tester.widget<TextField>(field);
    expect(box.controller!.text, 'Ki');
    expect(box.focusNode!.hasFocus, isTrue);
    expect(_suggestion('Kiama'), findsOneWidget);
    expect(find.text(progress), findsNothing);
    expect(find.widgetWithText(Card, 'Hornsby'), findsOneWidget);
  });

  testWidgets('a result picked early gains its distance later', (tester) async {
    final location = _SlowLocation();
    await _pumpScreen(
      tester,
      [_facility('1', 'Hornsby', 'Hornsby', '100', '1')],
      location: location,
      settle: false,
    );

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Hor');
    await _pumpFrames(tester);
    await tester.tap(_suggestion('Hornsby'));
    await _pumpFrames(tester);
    expect(find.widgetWithText(Card, 'Hornsby'), findsOneWidget);
    expect(find.text('Finding your location…'), findsOneWidget);
    expect(find.textContaining('Distance unavailable'), findsNothing);

    // Refreshing meanwhile does not ask for the location a second time.
    await tester.tap(find.byTooltip('Refresh'));
    await _pumpFrames(tester);
    expect(location.requests, 1);

    await location.succeed(tester);
    expect(find.text('14.5 km (straight-line)'), findsOneWidget);
    expect(find.widgetWithText(Card, 'Hornsby'), findsOneWidget);
  });

  testWidgets('retrying the location leaves the car parks on screen', (tester) async {
    final location = _SlowLocation();
    await _pumpScreen(
      tester,
      [_facility('1', 'Hornsby', 'Hornsby', '100', '1')],
      location: location,
      settle: false,
    );
    await location.fail(tester);

    await tester.tap(find.text('Try location again'));
    await _pumpFrames(tester);
    expect(location.requests, 2);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining('Finding your location'), findsOneWidget);

    await location.succeed(tester);
    expect(find.widgetWithText(Card, 'Hornsby'), findsOneWidget);
  });

  testWidgets('the location can be retried during a search', (tester) async {
    final location = _FakeLocation()
      ..error = LocationException('Could not find your location.');
    await _pumpScreen(
      tester,
      [_facility('1', 'Hornsby', 'Hornsby', '100', '1')],
      location: location,
    );
    await _pick(tester, 'Hornsby');
    final retry = find.text('Try location again');
    expect(find.textContaining('Distance unavailable'), findsOneWidget);

    location.error = null;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('14.5 km (straight-line)'), findsOneWidget);
    expect(retry, findsNothing);

    // It is offered beside an out-of-date distance too.
    location.error = LocationException('Location services are turned off.');
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('14.5 km (straight-line)'), findsOneWidget);
    expect(retry, findsOneWidget);
  });

  testWidgets('picking a search measures from where the user is now', (tester) async {
    final location = _FakeLocation();
    await _pumpScreen(
      tester,
      [_facility('1', 'Hornsby', 'Hornsby', '100', '1')],
      location: location,
    );

    location.position = (lat: -33.75, lng: 150.95);
    await _pick(tester, 'Hornsby');

    expect(find.text('7.2 km (straight-line)'), findsOneWidget);
    // Only the launch may prompt.
    expect(location.prompts, [true, false]);
  });

  testWidgets('returning to the app updates the location without a prompt', (tester) async {
    final location = _FakeLocation()
      ..error = LocationException('Location permission was denied.');
    await _pumpScreen(
      tester,
      [_facility('1', 'Hornsby', 'Hornsby', '100', '1')],
      location: location,
    );

    Future<void> go(List<AppLifecycleState> states) async {
      for (final state in states) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    // A permission prompt only makes the app inactive: no new request.
    await go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    expect(location.prompts, [true]);

    // Back from the phone settings, where permission was granted.
    location.error = null;
    await go([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(location.prompts, [true, false]);
    expect(find.byType(Card), findsOneWidget);
    expect(find.text('Try location again'), findsNothing);
  });

  for (final (name, size, textScale, keyboard) in [
    ('landscape with the keyboard', const Size(800, 360), 1.0, 200.0),
    ('a small screen, large text and the keyboard', const Size(320, 640), 2.0, 280.0),
    ('landscape with large text', const Size(800, 360), 2.0, 0.0),
  ]) {
    testWidgets('fits $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      // The longest messages come with a failed location.
      final location = _FakeLocation()
        ..error = LocationException(
          'Location permission is blocked. Enable it in the phone settings.',
        );
      await _pumpScreen(
        tester,
        [_facility('1', 'Hornsby', 'Hornsby', '100', '1')],
        location: location,
      );

      await tester.tap(find.byType(TextField));
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Hor');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(TextField), findsOneWidget);
      expect(_suggestion('Hornsby'), findsOneWidget);
    });
  }

  testWidgets('the distance fits a narrow screen with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await _pumpScreen(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);

    await _pick(tester, 'Hornsby');

    expect(find.text('14.5 km (straight-line)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a car park without occupancy data is not shown as free', (tester) async {
    await _pumpScreen(tester, [
      _facility('1', 'Hornsby', 'Hornsby', '200', '0')..remove('occupancy'),
    ]);

    expect(find.text('No Data'), findsOneWidget);
    expect(find.text('–'), findsOneWidget);
    expect(find.text('200 spaces'), findsOneWidget);
    expect(find.text('Available'), findsNothing);
    expect(
      tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value,
      0,
    );
    expect(
      find.bySemanticsLabel(RegExp('Hornsby, 200 spaces, availability unknown, No Data')),
      findsOneWidget,
    );
  });

  testWidgets('the navigation bar switches pages and keeps the search', (tester) async {
    await _pumpMain(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);

    expect(_selectedPage(tester), 0);
    expect(find.byIcon(Icons.home), findsOneWidget);
    Finder inBar(IconData icon) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(icon));
    expect(inBar(Icons.favorite_border), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    await _pick(tester, 'Hornsby');

    await _open(tester, 'Favourites');
    expect(_selectedPage(tester), 1);
    expect(inBar(Icons.favorite), findsOneWidget);
    expect(find.textContaining('No favourites added.'), findsOneWidget);
    expect(find.byType(Card), findsNothing);

    await _open(tester, 'Settings');
    expect(_selectedPage(tester), 2);
    expect(find.byIcon(Icons.settings), findsOneWidget);
    expect(find.byType(ParkAndRideMateTile), findsOneWidget);

    await _open(tester, 'Home');
    expect(_selectedPage(tester), 0);
    expect(find.byType(Card), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Hornsby',
    );
  });

  for (final (name, size) in [
    ('a small screen', const Size(320, 568)),
    ('landscape', const Size(640, 320)),
  ]) {
    testWidgets('every page fits $name with large text', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await _pumpMain(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);

      for (final label in ['Favourites', 'Settings', 'Home']) {
        await _open(tester, label);
        expect(tester.takeException(), isNull, reason: label);
      }
    });
  }

  /// Enough car parks to scroll, all beside [_FakeLocation].
  final many = [
    for (var i = 0; i < 30; i++)
      _facility('$i', 'Park $i', 'Suburb $i', '100', '1', latitude: '-33.8', longitude: '151.0'),
  ];

  double listOffset(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(
        // The car park list, not the search suggestions.
        of: find.byType(RefreshIndicator, skipOffstage: false),
        matching: find.byType(Scrollable, skipOffstage: false),
        skipOffstage: false,
      ))
      .position
      .pixels;

  testWidgets(
    'a status bar tap scrolls only the page on screen',
    (tester) async {
      tester.view.padding = const FakeViewPadding(top: 120);
      addTearDown(tester.view.reset);
      await _pumpMain(tester, many);

      // What iOS sends when the status bar is tapped.
      Future<void> tapStatusBar() async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.statusBar.name,
          SystemChannels.statusBar.codec
              .encodeMethodCall(const MethodCall('handleScrollToTop')),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      final scrolled = listOffset(tester);
      expect(scrolled, greaterThan(0));

      for (final page in ['Favourites', 'Settings']) {
        await _open(tester, page);
        await tapStatusBar();
        expect(listOffset(tester), scrolled, reason: page);
      }

      await _open(tester, 'Home');
      expect(listOffset(tester), scrolled);
      await tapStatusBar();
      expect(listOffset(tester), 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('Page Down scrolls only the page on screen', (tester) async {
    await _pumpMain(tester, many);

    Future<void> pageDown() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await pageDown();
    final scrolled = listOffset(tester);
    expect(scrolled, greaterThan(0));

    await _open(tester, 'Settings');
    await pageDown();
    expect(listOffset(tester), scrolled);

    await _open(tester, 'Home');
    await pageDown();
    expect(listOffset(tester), greaterThan(scrolled));
  });

  testWidgets('back returns to Home before leaving the app', (tester) async {
    await _pumpMain(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);

    for (final page in ['Favourites', 'Settings']) {
      await _open(tester, page);
      expect(await tester.binding.handlePopRoute(), isTrue, reason: page);
      await tester.pumpAndSettle();
      expect(_selectedPage(tester), 0, reason: page);
    }

    // Left to the system, which leaves the app.
    expect(await tester.binding.handlePopRoute(), isFalse);
  });

  testWidgets('leaving Home without a tap abandons a half-typed search', (tester) async {
    await _pumpMain(tester, [
      _facility('1', 'Hornsby', 'Hornsby', '100', '1'),
      _facility('2', 'Kiama', 'Kiama', '42', '6'),
    ]);
    final field = find.byType(TextField);

    // As a screen reader does it, with no touch outside the search box.
    Future<String> typeThenSwitch(String typed) async {
      await tester.tap(field);
      await tester.enterText(field, typed);
      await tester.pumpAndSettle();
      tester.widget<NavigationBar>(find.byType(NavigationBar)).onDestinationSelected!(1);
      await tester.pumpAndSettle();
      expect(_suggestionList, findsNothing);
      await _open(tester, 'Home');
      return tester.widget<TextField>(field).controller!.text;
    }

    expect(await typeThenSwitch('Kia'), isEmpty);

    await _pick(tester, 'Hornsby');
    expect(await typeThenSwitch('Kia'), 'Hornsby');
    expect(find.widgetWithText(Card, 'Hornsby'), findsOneWidget);

    // The search box carries on working.
    await _pick(tester, 'Kiama');
    expect(find.widgetWithText(Card, 'Kiama'), findsOneWidget);
  });

  testWidgets('a spinner stops animating while its page is hidden', (tester) async {
    await _pumpMain(
      tester,
      [_facility('1', 'Hornsby', 'Hornsby', '100', '1')],
      location: _SlowLocation(),
      settle: false,
    );
    expect(tester.binding.hasScheduledFrame, isTrue);

    // Settles only if nothing is still animating.
    await _open(tester, 'Settings');
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
    await _pumpFrames(tester);
    expect(tester.binding.hasScheduledFrame, isTrue);
  });

  for (final (name, size, textScale) in [
    ('landscape', const Size(640, 320), 1.0),
    ('a small screen with large text', const Size(320, 568), 2.0),
  ]) {
    testWidgets('a failed load can be retried in $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        throw http.ClientException(
          "SocketException: Failed host lookup: 'api.parkandridemate.com' "
          '(OS Error: No address associated with hostname, errno = 7)',
          request.url,
        );
      });
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final retry = find.widgetWithText(FilledButton, 'Retry');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(retry).bottom,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(NavigationBar)).dy),
      );
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(requests, 2);
    });
  }

  testWidgets('the list keeps its place when the layout changes', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pumpMain(tester, many);

    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    final scrolled = listOffset(tester);
    expect(scrolled, greaterThan(0));

    // Rotated while another page is shown, and back again.
    for (final size in const [Size(800, 400), Size(400, 800)]) {
      await _open(tester, 'Settings');
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await _open(tester, 'Home');
      expect(listOffset(tester), scrolled, reason: '$size');
    }

    // The keyboard shortens the page too.
    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 350);
    await tester.pumpAndSettle();
    expect(listOffset(tester), scrolled);
  });

  for (final (name, size, keyboard) in [
    ('the navigation bar', const Size(800, 360), 0.0),
    ('the keyboard', const Size(800, 360), 200.0),
  ]) {
    testWidgets('search suggestions stop above $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pumpMain(tester, many);

      await tester.tap(find.byType(TextField));
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();

      final list = find.descendant(of: _suggestionList, matching: find.byType(ListView));
      final limit = keyboard > 0
          ? size.height - keyboard
          : tester.getTopLeft(find.byType(NavigationBar)).dy;
      expect(tester.getRect(list).bottom, lessThanOrEqualTo(limit));
      expect(tester.takeException(), isNull);

      // A tap on the navigation bar reaches it, not a suggestion underneath.
      if (keyboard == 0) {
        await _open(tester, 'Settings');
        expect(_selectedPage(tester), 2);
      }
    });
  }

  testWidgets('search results are announced only while Home is shown', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpMain(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);
    List<String> announced() =>
        [for (final a in tester.takeAnnouncements()) a.message];

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(announced(), contains('No results found'));

    tester.widget<NavigationBar>(find.byType(NavigationBar)).onDestinationSelected!(2);
    await tester.pumpAndSettle();
    expect(announced(), isEmpty);

    await _open(tester, 'Home');
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hor');
    await tester.pumpAndSettle();
    expect(announced(), contains('Search results found'));
    semantics.dispose();
  });

  group('favourites', () {
    final three = [
      _facility('1', 'Hornsby', 'Hornsby', '100', '1'),
      _facility('2', 'Penrith', 'Penrith', '100', '2'),
      // Too far away to be listed on Home without a search.
      _facility('3', 'Kiama', 'Kiama', '42', '6', latitude: '-34.67', longitude: '150.85'),
    ];

    Finder heart(String name, {bool marked = false}) => find.byTooltip(
          marked ? 'Remove $name from favourites' : 'Add $name to favourites',
        );

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    /// The names on the cards shown, from the top down.
    List<String> order(WidgetTester tester) {
      final names = [
        for (final name in ['Hornsby', 'Penrith', 'Kiama'])
          if (find.widgetWithText(Card, name).evaluate().isNotEmpty) name,
      ];
      double top(String name) => tester.getTopLeft(find.widgetWithText(Card, name)).dy;
      return names..sort((a, b) => top(a).compareTo(top(b)));
    }

    Future<List<String>?> saved() =>
        SharedPreferencesAsync().getStringList('favourite_car_parks');

    /// Touches and holds a card, then drags it [distance] down the page.
    Future<void> holdAndDrag(WidgetTester tester, String name, double distance) async {
      final gesture = await tester.startGesture(tester.getCenter(find.text(name).last));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, distance / 10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    /// Marks all three, in the order given, and opens Favourites.
    Future<void> markAll(WidgetTester tester) async {
      await tap(tester, heart('Hornsby'));
      await tap(tester, heart('Penrith'));
      await _pick(tester, 'Kiama');
      await tap(tester, heart('Kiama'));
      await _open(tester, 'Favourites');
    }

    testWidgets('a marked card is listed, however far away', (tester) async {
      await _pumpMain(tester, three);
      expect(heart('Hornsby'), findsOneWidget);

      await _pick(tester, 'Kiama');
      await tap(tester, heart('Kiama'));
      expect(heart('Kiama', marked: true), findsOneWidget);

      await _open(tester, 'Favourites');
      expect(order(tester), ['Kiama']);
      expect(find.text('36'), findsOneWidget);
      expect(await saved(), ['3']);
    });

    testWidgets('unmarking on either page removes the card', (tester) async {
      await _pumpMain(tester, three);
      await tap(tester, heart('Hornsby'));
      await tap(tester, heart('Penrith'));
      await _open(tester, 'Favourites');
      expect(order(tester), ['Hornsby', 'Penrith']);

      await tap(tester, heart('Hornsby', marked: true));
      expect(order(tester), ['Penrith']);
      await _open(tester, 'Home');
      expect(heart('Hornsby'), findsOneWidget);

      await tap(tester, heart('Penrith', marked: true));
      await _open(tester, 'Favourites');
      expect(find.byType(Card), findsNothing);
      expect(find.textContaining('No favourites added.'), findsOneWidget);
      expect(await saved(), isEmpty);
    });

    testWidgets('touching and holding a card moves it', (tester) async {
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pumpMain(tester, three);
      await markAll(tester);
      expect(order(tester), ['Hornsby', 'Penrith', 'Kiama']);
      final height = tester.getSize(find.widgetWithText(Card, 'Hornsby')).height;

      // Down to the bottom.
      await holdAndDrag(tester, 'Hornsby', height * 2.5);
      expect(order(tester), ['Penrith', 'Kiama', 'Hornsby']);
      expect(await saved(), ['2', '3', '1']);

      // And back up to the top.
      await holdAndDrag(tester, 'Hornsby', -height * 2.5);
      expect(order(tester), ['Hornsby', 'Penrith', 'Kiama']);

      // A quick swipe scrolls without moving anything.
      await tester.drag(find.text('Hornsby').last, Offset(0, height * 2));
      await tester.pumpAndSettle();
      expect(order(tester), ['Hornsby', 'Penrith', 'Kiama']);
    });

    testWidgets('are kept with their order when the app restarts', (tester) async {
      await SharedPreferencesAsync().setStringList('favourite_car_parks', ['3', '1']);
      await _pumpMain(tester, three);
      expect(heart('Hornsby', marked: true), findsOneWidget);
      expect(heart('Penrith'), findsOneWidget);

      await _open(tester, 'Favourites');
      expect(order(tester), ['Kiama', 'Hornsby']);
    });

    testWidgets('one missing from the data keeps its place', (tester) async {
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await SharedPreferencesAsync()
          .setStringList('favourite_car_parks', ['1', 'gone', '2']);
      await _pumpMain(tester, three);
      await _open(tester, 'Favourites');
      expect(order(tester), ['Hornsby', 'Penrith']);

      await holdAndDrag(tester, 'Penrith', -250);
      expect(order(tester), ['Penrith', 'Hornsby']);
      expect(await saved(), ['2', 'gone', '1']);
    });

    testWidgets('refreshing either page updates both', (tester) async {
      var occupied = 1;
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response(
          jsonEncode([_facility('1', 'Hornsby', 'Hornsby', '100', '$occupied')]),
          200,
        );
      });
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await tap(tester, heart('Hornsby'));
      await _open(tester, 'Favourites');
      // The pages share one request.
      expect(requests, 1);

      occupied = 40;
      await tap(tester, find.byTooltip('Refresh'));
      expect(find.text('60'), findsOneWidget);
      await _open(tester, 'Home');
      expect(find.text('60'), findsOneWidget);

      occupied = 70;
      await tap(tester, find.byTooltip('Refresh'));
      await _open(tester, 'Favourites');
      expect(find.text('30'), findsOneWidget);

      occupied = 90;
      await tester.fling(find.byType(Card), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(find.text('10'), findsOneWidget);
      expect(requests, 4);
    });

    testWidgets('a failed load can be retried from Favourites', (tester) async {
      await SharedPreferencesAsync().setStringList('favourite_car_parks', ['1']);
      var online = false;
      final client = MockClient((request) async => online
          ? http.Response(jsonEncode(three), 200)
          : http.Response('', 500));
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await _open(tester, 'Favourites');
      expect(find.text('The car park service is unavailable right now (500). Please try again soon.'), findsOneWidget);

      online = true;
      await tap(tester, find.text('Retry'));
      expect(order(tester), ['Hornsby']);
    });

    testWidgets('the footnote sits where it does on Home', (tester) async {
      await SharedPreferencesAsync().setStringList('favourite_car_parks', ['1']);
      await _pumpMain(tester, three);
      final note = find.textContaining('Estimated availability');
      final inList = find.ancestor(of: note, matching: find.byType(Scrollable));

      final onHome = tester.getRect(note);
      await _open(tester, 'Favourites');
      expect(tester.getRect(note), onHome);
      expect(inList, findsNothing);

      // On a short screen it scrolls with the cards on both pages.
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      expect(inList, findsOneWidget);
      await _open(tester, 'Home');
      // Below the cards, so scrolled into view.
      await tester.drag(find.byType(ListView), const Offset(0, -1000));
      await tester.pumpAndSettle();
      expect(inList, findsOneWidget);
    });

    testWidgets('the button is announced apart from its card', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pumpMain(tester, [three.first]);

      expect(
        tester.getSemantics(heart('Hornsby')),
        isSemantics(tooltip: 'Add Hornsby to favourites', isButton: true, hasTapAction: true),
      );
      expect(find.bySemanticsLabel(RegExp('^Hornsby, 99 of 100')), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('screen readers can move a card from its description', (tester) async {
      final semantics = tester.ensureSemantics();
      await SharedPreferencesAsync().setStringList('favourite_car_parks', ['1', '2']);
      await _pumpMain(tester, three);
      await _open(tester, 'Favourites');

      final node = tester.getSemantics(find.bySemanticsLabel(RegExp('^Hornsby, 99 of 100')));
      final actions = {
        for (final id in node.getSemanticsData().customSemanticsActionIds!)
          CustomSemanticsAction.getAction(id)!.label: id,
      };
      expect(actions.keys, containsAll(['Move down', 'Move to the end']));
      // The button remains separate.
      expect(node.getSemanticsData().tooltip, isEmpty);
      expect(
        tester.getSemantics(heart('Hornsby', marked: true)),
        isSemantics(isButton: true, hasTapAction: true),
      );

      node.owner!.performAction(node.id, SemanticsAction.customAction, actions['Move down']);
      await tester.pumpAndSettle();
      expect(order(tester), ['Penrith', 'Hornsby']);
      expect(await saved(), ['2', '1']);
      semantics.dispose();
    });

    testWidgets('refreshing one page leaves the other where it was', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await SharedPreferencesAsync()
          .setStringList('favourite_car_parks', [for (var i = 0; i < 12; i++) '$i']);
      final many = [
        for (var i = 0; i < 30; i++)
          _facility('$i', 'Park $i', 'Suburb $i', '100', '1',
              latitude: '-33.8', longitude: '151.0'),
      ];
      Completer<void>? hold;
      final client = MockClient((request) async {
        await hold?.future;
        return http.Response(jsonEncode(many), 200);
      });
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();

      ScrollPosition position() => tester
          .state<ScrollableState>(find
              .descendant(of: find.byType(RefreshIndicator), matching: find.byType(Scrollable))
              .first)
          .position;

      for (final (page, other) in [('Home', 'Favourites'), ('Favourites', 'Home')]) {
        await _open(tester, page);
        position().jumpTo(600);
        await tester.pumpAndSettle();
        await _open(tester, other);

        // The cards stay, with a sign of progress, until the data arrives.
        hold = Completer();
        await tester.tap(find.byTooltip('Refresh'));
        await _pumpFrames(tester);
        expect(find.bySemanticsLabel('Refreshing'), findsOneWidget);
        expect(find.byType(Card), findsWidgets);
        hold.complete();
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Refreshing'), findsNothing);

        await _open(tester, page);
        expect(position().pixels, 600, reason: page);
      }
    });

    for (final leave in ['Back', 'the navigation bar']) {
      testWidgets('a card held while leaving by $leave is put back', (tester) async {
        tester.view.physicalSize = const Size(400, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await SharedPreferencesAsync()
            .setStringList('favourite_car_parks', ['1', '2', '3']);
        await _pumpMain(tester, three);
        await _open(tester, 'Favourites');
        final height = tester.getSize(find.widgetWithText(Card, 'Hornsby')).height;

        final gesture = await tester.startGesture(tester.getCenter(find.text('Hornsby').last));
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
        for (var i = 0; i < 10; i++) {
          await gesture.moveBy(Offset(0, height * 0.25));
          await tester.pump(const Duration(milliseconds: 50));
        }
        if (leave == 'Back') {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.widgetWithText(NavigationDestination, 'Home'), pointer: 7);
        }
        await tester.pumpAndSettle();
        await gesture.up();
        await tester.pumpAndSettle();
        // Home lists Hornsby and Penrith once each, with nothing floating over it.
        expect(_selectedPage(tester), 0);
        expect(find.text('Hornsby'), findsOneWidget);

        // Nothing moved, so nothing is waiting to be saved.
        await _open(tester, 'Favourites');
        expect(order(tester), ['Hornsby', 'Penrith', 'Kiama']);
        expect(await saved(), ['1', '2', '3']);
        expect(tester.takeException(), isNull);

        // The list still works.
        await holdAndDrag(tester, 'Hornsby', height * 2.5);
        expect(order(tester), ['Penrith', 'Kiama', 'Hornsby']);
        expect(await saved(), ['2', '3', '1']);
      });
    }

    testWidgets('a heart can retry reading the favourites', (tester) async {
      final storage = _FlakyStorage();
      SharedPreferencesAsyncPlatform.instance = storage;
      await SharedPreferencesAsync().setStringList('favourite_car_parks', ['2']);
      storage.failReads = true;
      await _pumpMain(tester, three);
      expect(tester.takeException(), isA<PlatformException>());

      await tap(tester, heart('Hornsby'));
      expect(tester.takeException(), isA<PlatformException>());
      expect(find.textContaining('Could not read your favourites.'), findsOneWidget);

      storage.failReads = false;
      await tap(tester, heart('Hornsby'));
      // Added to what was saved, not replacing it.
      expect(await saved(), ['2', '1']);
      expect(heart('Hornsby', marked: true), findsOneWidget);
      expect(heart('Penrith', marked: true), findsOneWidget);
    });

    testWidgets('a retry does not unmark a saved favourite', (tester) async {
      final storage = _FlakyStorage();
      SharedPreferencesAsyncPlatform.instance = storage;
      await SharedPreferencesAsync().setStringList('favourite_car_parks', ['1']);
      storage.failReads = true;
      await _pumpMain(tester, three);
      expect(tester.takeException(), isA<PlatformException>());

      storage.failReads = false;
      await tap(tester, heart('Hornsby'));
      expect(heart('Hornsby', marked: true), findsOneWidget);
      expect(await saved(), ['1']);
    });

    for (final change in ['marking', 'moving']) {
      testWidgets('a failure to save after $change is shown and can be retried',
          (tester) async {
        tester.view.physicalSize = const Size(400, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final storage = _FlakyStorage();
        SharedPreferencesAsyncPlatform.instance = storage;
        await SharedPreferencesAsync().setStringList('favourite_car_parks', ['1', '2']);
        await _pumpMain(tester, three);
        storage.failWrites = true;

        final List<String> expected;
        if (change == 'marking') {
          await tap(tester, heart('Hornsby', marked: true));
          expected = ['2'];
        } else {
          await _open(tester, 'Favourites');
          await holdAndDrag(tester, 'Hornsby', 250);
          expected = ['2', '1'];
        }
        expect(tester.takeException(), isA<PlatformException>());
        expect(find.textContaining('Could not save your favourites.'), findsOneWidget);
        expect(await saved(), ['1', '2']);

        storage.failWrites = false;
        await tap(tester, find.widgetWithText(SnackBarAction, 'Retry'));
        expect(await saved(), expected);
        expect(find.textContaining('Could not save your favourites.'), findsNothing);
      });
    }

    testWidgets('refreshing Favourites updates the location without a prompt', (tester) async {
      final location = _FakeLocation();
      await _pumpMain(tester, three, location: location);
      await tap(tester, heart('Hornsby'));
      await _open(tester, 'Favourites');

      location.position = (lat: -34.68, lng: 150.85);
      await tap(tester, find.byTooltip('Refresh'));
      await tester.fling(find.byType(Card), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(location.prompts, [true, false, false]);

      // Home lists what is near the new position.
      await _open(tester, 'Home');
      expect(find.widgetWithText(Card, 'Kiama'), findsOneWidget);
      expect(find.widgetWithText(Card, 'Hornsby'), findsNothing);

      // A refresh from Home may still prompt.
      await tap(tester, find.byTooltip('Refresh'));
      expect(location.prompts, [true, false, false, true]);
    });

    testWidgets('cards fit a narrow screen with large text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await SharedPreferencesAsync().setStringList('favourite_car_parks', ['1']);

      for (final scale in [1.0, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpWidget(const SizedBox());
        await _pumpMain(tester, [
          _facility('1', 'Campbelltown Farrow Rd (north)', 'Campbelltown', '1684', '1'),
        ]);
        await _open(tester, 'Favourites');
        expect(tester.takeException(), isNull, reason: '$scale');

        // The button covers neither the name nor the count.
        final button = tester.getRect(
          heart('Campbelltown Farrow Rd (north)', marked: true),
        );
        for (final text in ['Campbelltown Farrow Rd (north)', '1683']) {
          expect(
            tester.getRect(find.text(text)).overlaps(button),
            isFalse,
            reason: '$text at $scale',
          );
        }
      }
    });
  });

  group('when something goes wrong', () {
    final hornsby = _facility('1', 'Hornsby', 'Hornsby', '100', '1');
    final kiama = _facility('2', 'Kiama', 'Kiama', '100', '2');

    /// The app, with each request answered when the test chooses.
    Future<List<Completer<http.Response>>> pumpHeld(WidgetTester tester) async {
      final requests = <Completer<http.Response>>[];
      final client = MockClient((request) {
        requests.add(Completer());
        return requests.last.future;
      });
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await _pumpFrames(tester);
      return requests;
    }

    Future<void> answer(
      WidgetTester tester,
      Completer<http.Response> request,
      List<Map<String, dynamic>>? facilities,
    ) async {
      request.complete(facilities == null
          ? http.Response('', 500)
          : http.Response(jsonEncode(facilities), 200));
      await _pumpFrames(tester);
    }

    Future<void> refresh(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Refresh'));
      await _pumpFrames(tester);
    }

    const warning = 'Could not refresh. Showing the last readings.';

    testWidgets('a failed refresh keeps the cards on both pages', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await SharedPreferencesAsync()
          .setStringList('favourite_car_parks', [for (var i = 0; i < 12; i++) '$i']);
      final many = [
        for (var i = 0; i < 30; i++)
          _facility('$i', 'Park $i', 'Suburb $i', '100', '1',
              latitude: '-33.8', longitude: '151.0'),
      ];
      final requests = await pumpHeld(tester);
      await answer(tester, requests[0], many);

      ScrollPosition position() => tester
          .state<ScrollableState>(find
              .descendant(of: find.byType(RefreshIndicator), matching: find.byType(Scrollable))
              .first)
          .position;
      position().jumpTo(600);
      await _open(tester, 'Favourites');
      position().jumpTo(300);
      await tester.pumpAndSettle();

      await refresh(tester);
      await answer(tester, requests[1], null);
      expect(find.text(warning), findsOneWidget);
      expect(find.text('The car park service is unavailable right now (500). Please try again soon.'), findsNothing);
      expect(find.byType(Card), findsWidgets);
      expect(position().pixels, 300);
      await _open(tester, 'Home');
      expect(find.byType(TextField), findsOneWidget);
      expect(position().pixels, 600);

      // Retrying keeps the cards too, and the warning goes.
      await tester.tap(find.widgetWithText(SnackBarAction, 'Retry'));
      await _pumpFrames(tester);
      expect(requests, hasLength(3));
      expect(find.byType(Card), findsWidgets);
      await answer(tester, requests[2], many);
      expect(find.text(warning), findsNothing);
      expect(position().pixels, 600);
    });

    testWidgets('another refresh withdraws the warning', (tester) async {
      final requests = await pumpHeld(tester);
      await answer(tester, requests[0], [hornsby]);
      await refresh(tester);
      await answer(tester, requests[1], null);
      expect(find.text(warning), findsOneWidget);

      await refresh(tester);
      expect(find.text(warning), findsNothing);
      await answer(tester, requests[2], [hornsby]);
      expect(find.text(warning), findsNothing);
    });

    testWidgets('a failed first load shows only the error page', (tester) async {
      final requests = await pumpHeld(tester);
      await answer(tester, requests[0], null);
      expect(find.text('The car park service is unavailable right now (500). Please try again soon.'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('the search box follows a refresh that changes the names', (tester) async {
      final requests = await pumpHeld(tester);
      await answer(tester, requests[0], [hornsby, kiama]);
      final field = find.byType(TextField);
      String box() => tester.widget<TextField>(field).controller!.text;
      await _pick(tester, 'Kiama');

      // The searched name goes, and a new one arrives.
      await refresh(tester);
      await answer(tester, requests[1], [
        hornsby,
        _facility('3', 'Penrith', 'Penrith', '100', '3'),
      ]);
      await tester.pumpAndSettle();
      expect(box(), isEmpty);
      expect(find.byType(Card), findsNWidgets(2));
      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(_suggestion('Penrith'), findsOneWidget);
      expect(_suggestion('Kiama'), findsNothing);

      // Open suggestions are brought up to date, keeping what was typed.
      await tester.enterText(field, 'K');
      await tester.pumpAndSettle();
      expect(_suggestionList, findsNothing);
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.refresh)).onPressed!();
      await _pumpFrames(tester);
      await answer(tester, requests[2], [hornsby, kiama]);
      await tester.pumpAndSettle();
      expect(box(), 'K');
      expect(_suggestion('Kiama'), findsOneWidget);
    });

    testWidgets('a search that survives a refresh stays in the box', (tester) async {
      final requests = await pumpHeld(tester);
      await answer(tester, requests[0], [hornsby, kiama]);
      await _pick(tester, 'Kiama');
      await refresh(tester);
      await answer(tester, requests[1], [kiama]);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Kiama');
      expect(find.widgetWithText(Card, 'Kiama'), findsOneWidget);
    });

    testWidgets('an older refresh that finishes late changes nothing', (tester) async {
      final requests = await pumpHeld(tester);
      await answer(tester, requests[0], [hornsby, kiama]);
      await _pick(tester, 'Kiama');
      await refresh(tester);
      await refresh(tester);

      await answer(tester, requests[2], [
        hornsby,
        _facility('2', 'Kiama', 'Kiama', '100', '40'),
      ]);
      // Older data, without the car park searched for.
      await answer(tester, requests[1], [hornsby]);
      await tester.pumpAndSettle();
      String box() => tester.widget<TextField>(find.byType(TextField)).controller!.text;
      expect(box(), 'Kiama');
      expect(find.text('60'), findsOneWidget);
      expect(find.textContaining('km (straight-line)'), findsOneWidget);

      // Nor is it what a later failure falls back on.
      await refresh(tester);
      await answer(tester, requests[3], null);
      expect(find.text('60'), findsOneWidget);
      expect(box(), 'Kiama');
    });

    testWidgets('a stalled request gives up', (tester) async {
      final requests = await pumpHeld(tester);
      await tester.pump(const Duration(seconds: 21));
      await _pumpFrames(tester);
      const message = 'The car park data took too long to load. Please try again.';
      expect(find.text(message), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await _pumpFrames(tester);
      await answer(tester, requests[1], [hornsby]);
      await refresh(tester);
      await tester.pump(const Duration(seconds: 21));
      await _pumpFrames(tester);
      expect(find.text(warning), findsOneWidget);
      expect(find.bySemanticsLabel('Refreshing'), findsNothing);
      expect(find.byType(Card), findsOneWidget);
    });

    testWidgets('hearts tapped while the favourites are re-read are all kept',
        (tester) async {
      final storage = _FlakyStorage();
      SharedPreferencesAsyncPlatform.instance = storage;
      await SharedPreferencesAsync().setStringList('favourite_car_parks', ['old']);
      storage.failReads = true;
      await _pumpMain(tester, [hornsby, kiama]);
      expect(tester.takeException(), isA<PlatformException>());

      storage
        ..failReads = false
        ..holdReads = Completer();
      await tester.tap(find.byTooltip('Add Hornsby to favourites'));
      await tester.pump();
      await tester.tap(find.byTooltip('Add Kiama to favourites'));
      await tester.pump();
      storage.holdReads!.complete();
      await tester.pumpAndSettle();

      // One read at launch and one shared by both taps.
      expect(storage.reads, 2);
      expect(
        await SharedPreferencesAsync().getStringList('favourite_car_parks'),
        ['old', '1', '2'],
      );
    });

    testWidgets('warnings about favourites go once they no longer apply', (tester) async {
      final storage = _FlakyStorage();
      SharedPreferencesAsyncPlatform.instance = storage;
      storage.failReads = true;
      await _pumpMain(tester, [hornsby, kiama]);
      expect(tester.takeException(), isA<PlatformException>());

      Future<void> tap(String tooltip) async {
        await tester.tap(find.byTooltip(tooltip));
        await tester.pumpAndSettle();
      }

      await tap('Add Hornsby to favourites');
      expect(tester.takeException(), isA<PlatformException>());
      expect(find.textContaining('Could not read'), findsOneWidget);
      storage.failReads = false;
      await tap('Add Hornsby to favourites');
      expect(find.byType(SnackBar), findsNothing);

      storage.failWrites = true;
      await tap('Add Kiama to favourites');
      expect(tester.takeException(), isA<PlatformException>());
      expect(find.textContaining('Could not save'), findsOneWidget);
      // A later change saves the whole list.
      storage.failWrites = false;
      await tap('Remove Hornsby from favourites');
      expect(find.byType(SnackBar), findsNothing);
      expect(await SharedPreferencesAsync().getStringList('favourite_car_parks'), ['2']);

      // A warning closed by hand leaves nothing behind to withdraw.
      storage.failWrites = true;
      await tap('Remove Kiama from favourites');
      expect(tester.takeException(), isA<PlatformException>());
      await tap('Close');
      storage.failWrites = false;
      await tap('Add Kiama to favourites');
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('sliding between pages', () {
    final facilities = [_facility('1', 'Hornsby', 'Hornsby', '100', '1')];

    /// Where the left edge of the page with [text] in its app bar is.
    double left(WidgetTester tester, String title) => tester
        .getTopLeft(find.ancestor(
          of: find.descendant(of: find.byType(AppBar), matching: find.text(title)),
          matching: find.byType(AppBar),
        ))
        .dx;

    Future<void> startOpening(WidgetTester tester, String page) async {
      await tester.tap(find.widgetWithText(NavigationDestination, page));
      await tester.pump();
      await tester.pump(SlidingPages.duration ~/ 2);
    }

    testWidgets('both pages move, in the direction of the navigation bar', (tester) async {
      await _pumpMain(tester, facilities);
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;

      // To a page further along: it comes from the right.
      await startOpening(tester, 'Favourites');
      expect(left(tester, 'Park&Ride'), inExclusiveRange(-width, 0));
      expect(left(tester, 'Favourites'), inExclusiveRange(0, width));
      // The two stay side by side.
      expect(
        left(tester, 'Favourites') - left(tester, 'Park&Ride'),
        moreOrLessEquals(width),
      );
      await tester.pumpAndSettle();
      expect(left(tester, 'Favourites'), 0);
      expect(find.text('Park&Ride'), findsNothing);

      // And back from the left.
      await startOpening(tester, 'Home');
      expect(left(tester, 'Park&Ride'), inExclusiveRange(-width, 0));
      expect(left(tester, 'Favourites'), inExclusiveRange(0, width));
      await tester.pumpAndSettle();
      expect(left(tester, 'Park&Ride'), 0);
      expect(find.widgetWithText(AppBar, 'Favourites'), findsNothing);
    });

    testWidgets('changing course part way carries on from there', (tester) async {
      await _pumpMain(tester, facilities);
      await startOpening(tester, 'Favourites');
      final before = left(tester, 'Park&Ride');

      await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
      await tester.pump();
      expect(left(tester, 'Park&Ride'), moreOrLessEquals(before, epsilon: 1));
      await tester.pumpAndSettle();
      expect(left(tester, 'Park&Ride'), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('going to a page further off slides past the one between', (tester) async {
      await _pumpMain(tester, facilities);
      await startOpening(tester, 'Settings');
      // About halfway through, the page between is about centred.
      expect(left(tester, 'Favourites'), moreOrLessEquals(0, epsilon: 80));
      await tester.pumpAndSettle();
      expect(left(tester, 'Settings'), 0);
      expect(find.widgetWithText(AppBar, 'Favourites'), findsNothing);
    });

    testWidgets('the page being left cannot be used', (tester) async {
      await _pumpMain(tester, facilities);
      await startOpening(tester, 'Favourites');

      // Home is still partly in view, with its refresh button off to the left.
      await tester.tap(find.byType(TextField), warnIfMissed: false);
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isFalse);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a card already dropped settles and is saved when the page is left',
        (tester) async {
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await SharedPreferencesAsync()
          .setStringList('favourite_car_parks', ['1', '2', '3']);
      await _pumpMain(tester, [
        _facility('1', 'Hornsby', 'Hornsby', '100', '1'),
        _facility('2', 'Penrith', 'Penrith', '100', '2'),
        _facility('3', 'Kiama', 'Kiama', '42', '6'),
      ]);
      await _open(tester, 'Favourites');
      final height = tester.getSize(find.widgetWithText(Card, 'Hornsby')).height;

      final gesture = await tester.startGesture(tester.getCenter(find.text('Hornsby').last));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, height * 0.25));
        await tester.pump(const Duration(milliseconds: 50));
      }
      // Dropped, and the page left while the card is still settling.
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 20));
      tester.widget<NavigationBar>(find.byType(NavigationBar)).onDestinationSelected!(0);
      await tester.pumpAndSettle();
      expect(
        await SharedPreferencesAsync().getStringList('favourite_car_parks'),
        ['2', '3', '1'],
      );
    });

    testWidgets('a half-typed search is abandoned even if Home is left briefly',
        (tester) async {
      await _pumpMain(tester, facilities);
      final field = find.byType(TextField);
      await tester.tap(field);
      await tester.enterText(field, 'Hor');
      await tester.pumpAndSettle();

      void show(int page) =>
          tester.widget<NavigationBar>(find.byType(NavigationBar)).onDestinationSelected!(page);
      show(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      show(0);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    });
  });

  group('with Reduce Motion on', () {
    testWidgets('pages change at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await _pumpMain(tester, [_facility('1', 'Hornsby', 'Hornsby', '100', '1')]);

      await tester.tap(find.widgetWithText(NavigationDestination, 'Favourites'));
      await tester.pump();
      // No time has passed, and nothing is part way across.
      expect(find.text('Park&Ride'), findsNothing);
      expect(tester.getTopLeft(find.widgetWithText(AppBar, 'Favourites')).dx, 0);

      await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
      await tester.pump();
      expect(find.widgetWithText(AppBar, 'Favourites'), findsNothing);
      expect(tester.getTopLeft(find.byType(AppBar)).dx, 0);
      expect(find.text('Park&Ride'), findsOneWidget);
    });
  });

  group('settings', () {
    final facilities = [_facility('1', 'Hornsby', 'Hornsby', '100', '1')];

    Future<List<Uri>> openSettings(
      WidgetTester tester, {
      bool canOpen = true,
      bool tall = true,
    }) async {
      // Tall enough for the whole page, which is built only as far as it is seen.
      if (tall) {
        tester.view.physicalSize = const Size(800, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }
      final opened = <Uri>[];
      final client = MockClient((request) async => http.Response(jsonEncode(facilities), 200));
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
          openLink: (link) async {
            opened.add(link);
            return canOpen;
          },
        ),
      ));
      await tester.pumpAndSettle();
      await _open(tester, 'Settings');
      return opened;
    }

    testWidgets('name the app to a screen reader as the Home title does', (tester) async {
      final handle = tester.ensureSemantics();
      await openSettings(tester);
      expect(find.bySemanticsLabel('Park and Ride Mate'), findsOneWidget);
      expect(find.bySemanticsLabel('Park&Ride Mate'), findsNothing);
      // A heading, as the title it stands for was.
      final node = tester.getSemantics(find.bySemanticsLabel('Park and Ride Mate'));
      expect(node.flagsCollection.isHeader, isTrue);
      handle.dispose();
    });

    test('the app is called Park&Ride Mate everywhere it is named', () {
      expect(appName, 'Park&Ride Mate');
      // The names the phones show are in files, not code: XML writes "&" as &amp;.
      expect(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
        contains('android:label="Park&amp;Ride Mate"'),
      );
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(RegExp(r'CFBundleDisplayName</key>\s*<string>Park&amp;Ride Mate</string>').hasMatch(plist), isTrue);
      expect(RegExp(r'CFBundleName</key>\s*<string>Park&amp;Ride Mate</string>').hasMatch(plist), isTrue);
      expect(File('README.md').readAsLinesSync().first, '# Park&Ride Mate');
      // The old name is gone, in whatever way it is written, from what people
      // see and from the package, app ids and feedback address.
      for (final path in [
        'android/app/src/main/AndroidManifest.xml',
        'android/app/build.gradle.kts',
        'ios/Runner/Info.plist',
        'ios/Runner.xcodeproj/project.pbxproj',
        'pubspec.yaml',
        'lib/main.dart',
        'lib/screens/settings_screen.dart',
        'lib/screens/car_park_detail_screen.dart',
        'lib/brand.dart',
      ]) {
        final shown = File(path).readAsStringSync();
        // "Peak to Park", "PeakToPark", "peak-to-park" and the like.
        final squashed = shown.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
        expect(squashed, isNot(contains('peaktopark')), reason: path);
      }
    });

    test('Android and iOS share one app id, which MainActivity follows', () {
      // It comes from the parkandridemate.com domain and cannot change once
      // published. Neither "_" nor "-" is allowed on both platforms.
      const appId = 'com.parkandridemate.parkandridemateapplication';
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(RegExp(r'^\s*namespace = "([^"]*)"', multiLine: true).firstMatch(gradle)?[1], appId);
      expect(RegExp(r'^\s*applicationId = "([^"]*)"', multiLine: true).firstMatch(gradle)?[1], appId);
      // The manifest names the activity ".MainActivity", relative to the
      // namespace, so its package must match or the app cannot start.
      final activity = File('android/app/src/main/kotlin/${appId.replaceAll('.', '/')}/MainActivity.kt');
      expect(activity.existsSync(), isTrue, reason: activity.path);
      expect(activity.readAsLinesSync().first, 'package $appId');
      final bundleIds = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = ([^;]*);')
          .allMatches(File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync())
          .map((match) => match[1])
          .toSet();
      expect(bundleIds, {appId, '$appId.RunnerTests'});
    });

    test('the User-Agent for map tiles is the app name as a token', () {
      expect(userAgentName, 'ParkAndRideMate/1.0');
      expect(userAgentName, isNot(anyOf(contains(' '), contains('&'))));
    });

    testWidgets('the app is titled Park&Ride Mate', (tester) async {
      await tester.pumpWidget(MyApp(
        themeSetting: ThemeSetting(),
        home: const SizedBox(),
      ));
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'Park&Ride Mate');
    });

    testWidgets('have a picture that is in the bundle, square, and fits the clip',
        (tester) async {
      await tester.runAsync(() async {
        // The asset is declared, so it loads, and it decodes.
        final image = await _Picture.load(ParkAndRideMateTile.asset);
        expect(image.width, image.height, reason: 'it is shown in a square');
        bool white(double x, double y) {
          final rgb = image.rgbAt(x.round(), y.round());
          return (rgb >> 16) > 200 && (rgb >> 8 & 0xFF) > 200 && (rgb & 0xFF) > 200;
        }

        // Just inside the clip's rounded corner (a quarter circle in each
        // corner) there is picture, not the white outside the picture's tile.
        final r = image.width * ParkAndRideMateTile.cornerRadiusShare;
        final last = image.width - 1.0;
        for (var degrees = 0; degrees <= 90; degrees += 10) {
          final dx = (r - 2) * math.cos(degrees * math.pi / 180);
          final dy = (r - 2) * math.sin(degrees * math.pi / 180);
          for (final (x, y) in [
            (r - dx, r - dy),
            (last - r + dx, r - dy),
            (r - dx, last - r + dy),
            (last - r + dx, last - r + dy),
          ]) {
            expect(white(x, y), isFalse, reason: 'white at ${x.round()},${y.round()}');
          }
        }
      });
    });

    testWidgets('have a picture whose blue is exactly the app bar blue', (tester) async {
      await tester.runAsync(() async {
        final image = await _Picture.load(ParkAndRideMateTile.asset);
        // Every pixel inside the tile, clear of its softened edge and the
        // white outside its rounded corners.
        final margin = (image.width * 0.08).round();
        final counts = <int, int>{};
        for (var y = margin; y < image.height - margin; y++) {
          for (var x = margin; x < image.width - margin; x++) {
            final rgb = image.rgbAt(x, y);
            counts[rgb] = (counts[rgb] ?? 0) + 1;
          }
        }
        final total = counts.values.fold(0, (sum, n) => sum + n);
        // The background is the most common colour, and it is the app's blue.
        final mostCommon = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
        expect(mostCommon, _brandRgb);
        // No second blue: shades near it come only from softened edges around
        // the figures and text, spread thinly over many colours. A patch or
        // band of another blue would be one shade covering much of the tile.
        int channelGap(int a, int b, int shift) => ((a >> shift & 0xFF) - (b >> shift & 0xFF)).abs();
        for (final MapEntry(key: rgb, value: n) in counts.entries) {
          final gap = [16, 8, 0].map((shift) => channelGap(rgb, _brandRgb, shift)).reduce(math.max);
          if (gap > 0 && gap <= 40) {
            expect(n / total, lessThan(0.01),
                reason: '0x${rgb.toRadixString(16).padLeft(6, '0')} is a second blue');
          }
        }
      });
    });

    testWidgets('describe the app, its version and where feedback goes', (tester) async {
      await openSettings(tester);

      // The picture, which names the app, in place of a title.
      final picture = find.byType(ParkAndRideMateTile);
      expect(picture, findsOneWidget);
      final image = tester.widget<Image>(find.descendant(of: picture, matching: find.byType(Image)));
      expect((image.image as AssetImage).assetName, 'assets/images/park_and_ride_mate.png');
      expect(tester.takeException(), isNull);
      // Above the description.
      expect(tester.getBottomLeft(picture).dy,
          lessThan(tester.getTopLeft(find.textContaining('how many spaces are free')).dy));
      expect(find.textContaining('how many spaces are free'), findsOneWidget);
      expect(find.text('1.0.0 (1)'), findsOneWidget);
      expect(find.textContaining('Transport for NSW'), findsOneWidget);
      expect(find.text('feedback@parkandridemate.com'), findsOneWidget);
    });

    testWidgets('the feedback button opens an email to the feedback address', (tester) async {
      final opened = await openSettings(tester);

      await tester.tap(find.text('Send feedback'));
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      final link = opened.single;
      expect(link.scheme, 'mailto');
      expect(link.path, 'feedback@parkandridemate.com');
      // Spaces are %20, as some email apps show a + as it is.
      expect(link.toString(), isNot(contains('+')));
      expect(link.queryParameters['subject'], 'Park&Ride Mate feedback');
      expect(link.queryParameters['body'], contains('App version: 1.0.0 (1)'));
      expect(find.byType(SnackBar), findsNothing);
    });

    /// Stands in for the clipboard, returning what was copied to it so far.
    List<String> mockClipboard(WidgetTester tester) {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
          (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      return copied;
    }

    testWidgets('without an email app the address is copied', (tester) async {
      final copied = mockClipboard(tester);
      await openSettings(tester, canOpen: false);

      await tester.tap(find.text('Send feedback'));
      await tester.pumpAndSettle();

      expect(copied, ['feedback@parkandridemate.com']);
      expect(
        find.text('No email app found. The address feedback@parkandridemate.com was copied.'),
        findsOneWidget,
      );
    });

    testWidgets('an email app that fails is treated as missing', (tester) async {
      // Tall enough for the whole page, which is built only as far as it is seen.
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final copied = mockClipboard(tester);
      await tester.pumpWidget(MaterialApp(
        home: SettingsScreen(
          themeSetting: ThemeSetting(),
          openLink: (link) async => throw StateError('no handler'),
        ),
      ));
      await tester.tap(find.text('Send feedback'));
      await tester.pumpAndSettle();

      expect(copied, ['feedback@parkandridemate.com']);
      expect(find.textContaining('No email app found.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unreadable version does not stop the page', (tester) async {
      // Tall enough for the whole page, which is built only as far as it is seen.
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = <Uri>[];
      final info = Completer<PackageInfo>();
      await tester.pumpWidget(MaterialApp(
        home: SettingsScreen(
          themeSetting: ThemeSetting(),
          packageInfo: info.future,
          openLink: (link) async {
            opened.add(link);
            return true;
          },
        ),
      ));
      info.completeError(StateError('no plugin'));
      await tester.pumpAndSettle();
      expect(find.text('Unavailable'), findsOneWidget);

      await tester.tap(find.text('Send feedback'));
      await tester.pumpAndSettle();
      expect(opened.single.queryParameters['body'], contains('App version: unknown'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the privacy policy opens in the browser', (tester) async {
      final opened = await openSettings(tester);

      await tester.tap(find.text('Privacy Policy'));
      await tester.pumpAndSettle();

      expect(opened.map((link) => link.toString()), ['https://parkandridemate.com/privacy-policy']);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('the rows that leave the app say so to a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      await openSettings(tester);
      for (final row in ['Privacy Policy', 'Send feedback']) {
        expect(find.bySemanticsLabel(RegExp('$row.*Opens outside the app', dotAll: true)), findsOneWidget, reason: row);
      }
      handle.dispose();
    });

    testWidgets('without a browser the privacy policy link is copied', (tester) async {
      final copied = mockClipboard(tester);
      await openSettings(tester, canOpen: false);

      await tester.tap(find.text('Privacy Policy'));
      await tester.pumpAndSettle();

      expect(copied, ['https://parkandridemate.com/privacy-policy']);
      expect(
        find.text('Could not open the privacy policy. The link https://parkandridemate.com/privacy-policy was copied.'),
        findsOneWidget,
      );
    });

    testWidgets('a browser that fails is treated as missing', (tester) async {
      final copied = mockClipboard(tester);
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: SettingsScreen(
          themeSetting: ThemeSetting(),
          openLink: (link) async => throw StateError('no handler'),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Privacy Policy'));
      await tester.pumpAndSettle();

      expect(copied, ['https://parkandridemate.com/privacy-policy']);
      expect(find.textContaining('Could not open the privacy policy'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fit a small screen with large text', (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await openSettings(tester, tall: false);

      // The page scrolls to the last item.
      await tester.scrollUntilVisible(find.text('Send feedback'), 200);
      expect(tester.takeException(), isNull);
    });
  });

  group('dark mode', () {
    final facilities = [_facility('1', 'Hornsby', 'Hornsby', '100', '1')];

    Future<ThemeSetting> pumpApp(
      WidgetTester tester, {
      ThemeSetting? setting,
      List<Map<String, dynamic>>? data,
    }) async {
      final theme = setting ?? ThemeSetting();
      final client = MockClient(
        (request) async => http.Response(jsonEncode(data ?? facilities), 200),
      );
      await tester.pumpWidget(MyApp(
        themeSetting: theme,
        home: MainScreen(
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
          themeSetting: theme,
        ),
      ));
      await tester.pumpAndSettle();
      return theme;
    }

    Brightness shown(WidgetTester tester) =>
        Theme.brightnessOf(tester.element(find.byType(MainScreen)));

    void phoneIs(WidgetTester tester, Brightness brightness) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
    }

    Future<void> choose(WidgetTester tester, String option) async {
      await _open(tester, 'Settings');
      await tester.tap(find.byIcon(Icons.dark_mode_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(RadioListTile<ThemeMode>, option));
      await tester.pumpAndSettle();
    }

    test('starts with the phone, and keeps what is chosen', () async {
      final setting = ThemeSetting();
      await setting.load();
      expect(setting.mode, ThemeMode.system);

      expect(await setting.select(ThemeMode.dark), isTrue);
      expect(await SharedPreferencesAsync().getString('theme_mode'), 'dark');
      final later = ThemeSetting();
      await later.load();
      expect(later.mode, ThemeMode.dark);

      await SharedPreferencesAsync().setString('theme_mode', 'purple');
      await later.load();
      expect(later.mode, ThemeMode.system);
    });

    test('falls back to the phone if the choice cannot be read or saved', () async {
      final storage = _FlakyStorage();
      SharedPreferencesAsyncPlatform.instance = storage;
      final setting = ThemeSetting();
      var reports = 0;
      final previous = FlutterError.onError;
      FlutterError.onError = (details) => reports++;
      addTearDown(() => FlutterError.onError = previous);

      storage.failReads = true;
      await setting.load();
      expect(setting.mode, ThemeMode.system);

      storage.failWrites = true;
      expect(await setting.select(ThemeMode.light), isFalse);
      // Still in effect until the app closes.
      expect(setting.mode, ThemeMode.light);
      expect(reports, 2);
    });

    testWidgets('the menu offers the three modes and shows the current one', (tester) async {
      await pumpApp(tester);
      await _open(tester, 'Settings');
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Dark mode'),
          matching: find.text('System/Auto mode'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.dark_mode_outlined));
      await tester.pumpAndSettle();
      final options = find.byType(RadioListTile<ThemeMode>);
      expect(options, findsNWidgets(3));
      expect(
        [for (final o in options.evaluate()) (o.widget as RadioListTile<ThemeMode>).value],
        [ThemeMode.light, ThemeMode.dark, ThemeMode.system],
      );
      expect(find.text('Light mode'), findsOneWidget);
      expect(find.text('System/Auto mode'), findsWidgets);
      final group = tester.widget<RadioGroup<ThemeMode>>(find.byType(RadioGroup<ThemeMode>));
      expect(group.groupValue, ThemeMode.system);

      // Closing the menu changes nothing.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<ThemeMode>), findsNothing);
      expect(shown(tester), Brightness.light);
    });

    testWidgets('light and dark mode override the phone', (tester) async {
      phoneIs(tester, Brightness.dark);
      final setting = await pumpApp(tester);
      expect(shown(tester), Brightness.dark);

      await choose(tester, 'Light mode');
      expect(shown(tester), Brightness.light);
      expect(setting.mode, ThemeMode.light);
      expect(find.text('Light mode'), findsOneWidget);
      expect(await SharedPreferencesAsync().getString('theme_mode'), 'light');

      phoneIs(tester, Brightness.light);
      await choose(tester, 'Dark mode');
      expect(shown(tester), Brightness.dark);
      expect(await SharedPreferencesAsync().getString('theme_mode'), 'dark');
    });

    testWidgets("the phone's mode is followed as it changes", (tester) async {
      phoneIs(tester, Brightness.light);
      await pumpApp(tester);
      await choose(tester, 'Dark mode');
      await choose(tester, 'System/Auto mode');
      expect(shown(tester), Brightness.light);

      phoneIs(tester, Brightness.dark);
      await tester.pumpAndSettle();
      expect(shown(tester), Brightness.dark);
      phoneIs(tester, Brightness.light);
      await tester.pumpAndSettle();
      expect(shown(tester), Brightness.light);
    });

    testWidgets('a saved choice is in effect from the first frame', (tester) async {
      await SharedPreferencesAsync().setString('theme_mode', 'dark');
      final setting = ThemeSetting();
      await setting.load();
      await tester.pumpWidget(MyApp(
        themeSetting: setting,
        home: const Scaffold(body: Text('first frame')),
      ));
      expect(Theme.brightnessOf(tester.element(find.text('first frame'))), Brightness.dark);
    });

    testWidgets('tapping the mode already chosen closes the menu', (tester) async {
      await pumpApp(tester);
      await _open(tester, 'Settings');
      await tester.tap(find.byIcon(Icons.dark_mode_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.text('System/Auto mode'),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
      expect(find.text('System/Auto mode'), findsOneWidget);
    });

    testWidgets('a choice that failed to save is saved when chosen again', (tester) async {
      final storage = _FlakyStorage();
      SharedPreferencesAsyncPlatform.instance = storage;
      await pumpApp(tester);
      storage.failWrites = true;
      await choose(tester, 'Dark mode');
      expect(tester.takeException(), isA<PlatformException>());

      storage.failWrites = false;
      await choose(tester, 'Dark mode');
      expect(await SharedPreferencesAsync().getString('theme_mode'), 'dark');
    });

    testWidgets('a slow read does not undo a choice made meanwhile', (tester) async {
      final setting = ThemeSetting();
      await SharedPreferencesAsync().setString('theme_mode', 'light');
      final loading = setting.load();
      await setting.select(ThemeMode.dark);
      await loading;
      expect(setting.mode, ThemeMode.dark);
      expect(await SharedPreferencesAsync().getString('theme_mode'), 'dark');
    });

    testWidgets('a choice that cannot be saved still applies, with a warning', (tester) async {
      final storage = _FlakyStorage();
      SharedPreferencesAsyncPlatform.instance = storage;
      await pumpApp(tester);
      storage.failWrites = true;

      await choose(tester, 'Dark mode');
      expect(tester.takeException(), isA<PlatformException>());
      expect(shown(tester), Brightness.dark);
      expect(find.textContaining('Could not save your choice.'), findsOneWidget);
    });

    /// How far apart two colours are, from 1 to 21.
    double contrast(Color a, Color b) {
      final light = a.computeLuminance() > b.computeLuminance() ? a : b;
      final dark = identical(light, a) ? b : a;
      return (light.computeLuminance() + 0.05) / (dark.computeLuminance() + 0.05);
    }

    for (final brightness in Brightness.values) {
      testWidgets('the card colours can be read in ${brightness.name} mode', (tester) async {
        await SharedPreferencesAsync()
            .setString('theme_mode', brightness == Brightness.dark ? 'dark' : 'light');
        final setting = ThemeSetting();
        await setting.load();
        // Spaces occupied out of 200: plenty, filling up, almost full, full.
        for (final occupied in [0, 150, 190, 200]) {
          await tester.pumpWidget(const SizedBox());
          await pumpApp(tester, setting: setting, data: [
            _facility('1', 'Hornsby', 'Hornsby', '200', '$occupied'),
          ]);
          final reason = '$occupied of 200 in ${brightness.name} mode';
          final surface = Theme.of(tester.element(find.byType(Card))).colorScheme.surfaceContainerLow;

          final count = tester.widget<Text>(find.text('${200 - occupied}'));
          final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
          // Large text and a graphic need 3 to 1; small text 4.5 to 1.
          expect(contrast(count.style!.color!, surface), greaterThanOrEqualTo(3), reason: reason);
          expect(contrast(bar.color!, bar.backgroundColor!), greaterThanOrEqualTo(1.5),
              reason: reason);
          expect(contrast(bar.color!, surface), greaterThanOrEqualTo(3), reason: reason);
          final chip = tester.widget<Container>(
            find
                .ancestor(
                  of: find.text(const {0: 'Available', 150: 'Filling Up', 190: 'Almost Full', 200: 'Full'}[occupied]!),
                  matching: find.byType(Container),
                )
                .first,
          );
          final chipText = tester.widget<Text>(
            find.text(const {0: 'Available', 150: 'Filling Up', 190: 'Almost Full', 200: 'Full'}[occupied]!),
          );
          final chipColour = (chip.decoration! as BoxDecoration).color!;
          expect(
            contrast(chipText.style!.color!, chipColour),
            greaterThanOrEqualTo(4.5),
            reason: reason,
          );
          // Light text on dark colours in dark mode, and the other way round in
          // light mode, rather than the light palette on a dark card.
          final isDark = brightness == Brightness.dark;
          expect(
            chipText.style!.color!.computeLuminance() > chipColour.computeLuminance(),
            isDark,
            reason: reason,
          );
          expect(
            count.style!.color!.computeLuminance() > surface.computeLuminance(),
            isDark,
            reason: reason,
          );
        }
      });
    }

    testWidgets('a car park without data is readable in dark mode', (tester) async {
      await SharedPreferencesAsync().setString('theme_mode', 'dark');
      final setting = ThemeSetting();
      await setting.load();
      await pumpApp(tester, setting: setting, data: [
        _facility('1', 'Hornsby', 'Hornsby', '200', '0')..remove('occupancy'),
      ]);
      final surface = Theme.of(tester.element(find.byType(Card))).colorScheme.surfaceContainerLow;
      final chip = tester.widget<Container>(
        find.ancestor(of: find.text('No Data'), matching: find.byType(Container)).first,
      );
      expect(
        contrast(tester.widget<Text>(find.text('No Data')).style!.color!,
            (chip.decoration! as BoxDecoration).color!),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrast(tester.widget<Text>(find.text('–')).style!.color!, surface),
          greaterThanOrEqualTo(3));
    });

    testWidgets('icons use a blue that stands out in each mode', (tester) async {
      await pumpApp(tester);
      Color? heart() =>
          tester.widget<Icon>(find.descendant(
            of: find.byTooltip('Add Hornsby to favourites'),
            matching: find.byType(Icon),
          )).color;
      expect(heart(), brandBlue);

      await choose(tester, 'Dark mode');
      await _open(tester, 'Home');
      expect(heart(), brandBlueOnDark);
      final surface = Theme.of(tester.element(find.byType(Scaffold).first))
          .colorScheme
          .surface;
      expect(contrast(brandBlueOnDark, surface), greaterThanOrEqualTo(4.5));
    });

    testWidgets('every page fits in dark mode on a small screen with large text',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await SharedPreferencesAsync().setString('theme_mode', 'dark');
      final setting = ThemeSetting();
      await setting.load();
      await pumpApp(tester, setting: setting);

      for (final page in ['Favourites', 'Settings', 'Home']) {
        await _open(tester, page);
        expect(tester.takeException(), isNull, reason: page);
      }
    });
  });

  testWidgets('refreshing follows the user to a new location', (tester) async {
    final location = _FakeLocation();
    await _pumpScreen(
      tester,
      [
        _facility('1', 'Hornsby', 'Hornsby', '100', '1'),
        _facility('2', 'Kiama', 'Kiama', '42', '6', latitude: '-34.67', longitude: '150.85'),
      ],
      location: location,
    );

    await _pick(tester, 'Hornsby');
    expect(find.textContaining('14.5 km'), findsOneWidget);

    Future<void> refresh() async {
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
    }

    // A small move keeps the suburb and updates its distance.
    location.position = (lat: -33.75, lng: 150.95);
    await refresh();
    expect(find.textContaining('7.2 km'), findsOneWidget);

    // Moving far away keeps the searched suburb.
    location.position = (lat: -34.68, lng: 150.85);
    await refresh();
    expect(find.widgetWithText(Card, 'Hornsby'), findsOneWidget);
    expect(find.text('Kiama'), findsNothing);
    expect(find.textContaining('109.2 km'), findsOneWidget);

    // The nearby list follows the new location too.
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Card, 'Kiama'), findsOneWidget);
    expect(find.widgetWithText(Card, 'Hornsby'), findsNothing);
    expect(find.text('1 car park within 20 km'), findsOneWidget);

    // A failed pull to refresh keeps what the last position showed.
    location.error = LocationException('Location services are turned off.');
    await tester.fling(find.byType(Card), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Card, 'Kiama'), findsOneWidget);
    expect(
      find.text('Location services are turned off. '
          '1 car park within 20 km of your last known location'),
      findsOneWidget,
    );
    expect(find.text('Try location again'), findsOneWidget);

    await _pick(tester, 'Kiama');
    expect(find.textContaining('km (straight-line)'), findsOneWidget);
    expect(
      find.text('Location services are turned off. '
          'Distance is from your last known location.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  group('car park details', () {
    final facilities = [
      _facility('1', 'Hills Showground', 'Castle Hill', '200', '50'),
      _facility('2', 'Hornsby', 'Hornsby', '100', '95'),
    ];

    /// Two readings a day for the past week: 90% full at 8 am, 10% at 2 am.
    String history(String date) => jsonEncode([
          {
            'MessageDate': '${date}T08:00:00',
            'occupancy': {'total': '180'},
          },
          {
            'MessageDate': '${date}T02:00:00',
            'occupancy': {'total': '20'},
          },
        ]);

    Future<void> pump(
      WidgetTester tester, {
      int historyStatus = 200,
      List<String>? requests,
      LocationService? location,
      Future<bool> Function(Uri)? openLink,
    }) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = MockClient((request) async {
        requests?.add(request.url.toString());
        if (request.url.path.contains('history')) {
          return historyStatus == 200
              ? http.Response(history(request.url.queryParameters['eventdate']!), 200)
              : http.Response('no', historyStatus);
        }
        return http.Response(jsonEncode(facilities), 200);
      });
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: location ?? _FakeLocation(),
          openLink: openLink,
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> openHills(WidgetTester tester) async {
      await tester.tap(find.text('Hills Showground'));
      await tester.pumpAndSettle();
    }

    testWidgets('tapping a card shows the car park in detail', (tester) async {
      await pump(tester);
      await openHills(tester);

      expect(find.text('Car park details'), findsOneWidget);
      expect(find.text('Hills Showground'), findsOneWidget);
      expect(find.text('Castle Hill'), findsOneWidget);
      expect(find.text('200'), findsOneWidget);
      expect(find.text('150'), findsOneWidget);
      expect(find.text('Total spaces'), findsOneWidget);
      expect(find.text('Available now'), findsOneWidget);
      expect(find.textContaining('11:08 AM'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d+\.\d km from you')), findsOneWidget);
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.textContaining('OpenStreetMap'), findsOneWidget);
    });

    testWidgets('Back returns to the list', (tester) async {
      await pump(tester);
      await openHills(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Car park details'), findsNothing);
      expect(find.text('Hills Showground'), findsOneWidget);
    });

    testWidgets('the heart marks a favourite without opening the details', (tester) async {
      await pump(tester);
      await tester.tap(find.byTooltip('Add Hills Showground to favourites'));
      await tester.pumpAndSettle();
      expect(find.text('Car park details'), findsNothing);
      expect(find.byTooltip('Remove Hills Showground from favourites'), findsOneWidget);
    });

    testWidgets('a favourite opens the details too', (tester) async {
      await pump(tester);
      await tester.tap(find.byTooltip('Add Hills Showground to favourites'));
      await tester.pumpAndSettle();
      await _open(tester, 'Favourites');
      await openHills(tester);
      expect(find.text('Car park details'), findsOneWidget);
      expect(find.text('Castle Hill'), findsOneWidget);
    });

    testWidgets('busy times are a bar graph with a tab for each day', (tester) async {
      final requests = <String>[];
      await pump(tester, requests: requests);
      await openHills(tester);

      expect(find.byType(Tab), findsNWidgets(7));
      expect(find.text('By day of the week'), findsNothing);
      // It opens on today, in NSW.
      final tabs = tester.widget<TabBar>(find.byType(TabBar)).controller!;
      expect(tabs.index, nswTime().weekday - DateTime.monday);

      BusyBars bars() => tester.widget<BusyBars>(find.byType(BusyBars));
      expect(bars().values, hasLength(24));
      expect(bars().values[8], closeTo(0.9, 1e-9));
      expect(bars().values[2], closeTo(0.1, 1e-9));
      expect(bars().values[5], isNull);
      expect(bars().description, contains('Busiest around 8:00 AM, about 90% full'));
      expect(bars().description, contains('Quietest around 2:00 AM, about 10% full'));

      // Another day has its own hours.
      await tester.tap(find.byType(Tab).at(4));
      await tester.pumpAndSettle();
      expect(tabs.index, 4);
      expect(bars().description, contains('on Friday'));
      expect(find.byType(BusyBars), findsOneWidget);
      // A week of days, a request each.
      expect(requests.where((r) => r.contains('history')), hasLength(7));
      expect(requests.where((r) => r.contains('facility=1')), hasLength(7));
    });

    testWidgets('busy times that cannot be loaded say so, and can be retried', (tester) async {
      await pump(tester, historyStatus: 500);
      await openHills(tester);
      expect(find.textContaining('Busy times are not available'), findsOneWidget);
      expect(find.byType(BusyBars), findsNothing);
      // The rest of the page is unaffected.
      expect(find.text('200'), findsOneWidget);
      expect(find.byType(FlutterMap), findsOneWidget);
    });

    testWidgets('without a position, the distance says why and can be retried', (tester) async {
      final location = _FakeLocation()..error = LocationException('Location permission was denied.');
      await pump(tester, location: location);
      await _pick(tester, 'Castle Hill');
      await openHills(tester);
      expect(find.text('Location permission was denied.'), findsOneWidget);

      location.error = null;
      await tester.tap(find.widgetWithText(TextButton, 'Retry').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('km from you'), findsOneWidget);
      // The first look-up did not prompt; the retry may.
      expect(location.prompts.last, isTrue);
    });

    testWidgets('Directions offers Google Maps or Waze', (tester) async {
      final opened = <Uri>[];
      await pump(tester, openLink: (uri) async {
        opened.add(uri);
        return true;
      });
      await openHills(tester);
      await tester.tap(find.text('Directions'));
      await tester.pumpAndSettle();
      expect(find.text('Google Maps'), findsOneWidget);
      expect(find.text('Waze'), findsOneWidget);
      // Nothing opens until one is chosen.
      expect(opened, isEmpty);

      await tester.tap(find.text('Google Maps'));
      await tester.pumpAndSettle();
      expect(opened.single.host, 'www.google.com');
      expect(opened.single.queryParameters['query'], '-33.700000,150.900000');
      expect(find.text('Waze'), findsNothing);

      await tester.tap(find.text('Directions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Waze'));
      await tester.pumpAndSettle();
      expect(opened, hasLength(2));
      expect(opened.last.host, 'waze.com');
      expect(opened.last.queryParameters['ll'], '-33.700000,150.900000');
      // It shows the car park; it does not start a journey.
      expect(opened.last.queryParameters.containsKey('navigate'), isFalse);
    });

    test('the map links write coordinates in full', () {
      // Not "1.0e-7", which neither app could read.
      final link = MapApp.waze.link(-33.7, 1e-7);
      expect(link.queryParameters['ll'], '-33.700000,0.000000');
      expect(MapApp.google.link(-33.7, 1e-7).queryParameters['query'], '-33.700000,0.000000');
    });

    testWidgets('the choice of map app has a heading and only one sheet', (tester) async {
      await pump(tester);
      await openHills(tester);
      // Two quick taps, before the first sheet is up.
      await tester.tap(find.text('Directions'));
      await tester.tap(find.text('Directions'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Open the car park in'), findsOneWidget);
      expect(find.text('Waze'), findsOneWidget);
    });

    testWidgets('the link uses the car park as refreshed while choosing', (tester) async {
      final opened = <Uri>[];
      await pump(tester, openLink: (uri) async {
        opened.add(uri);
        return true;
      });
      await openHills(tester);
      await tester.tap(find.text('Directions'));
      await tester.pumpAndSettle();

      final original = facilities[0];
      addTearDown(() => facilities[0] = original);
      facilities[0] = _facility('1', 'Hills Showground', 'Castle Hill', '200', '50',
          latitude: '-33.71', longitude: '150.91');
      tester
          .widget<CarParkScreen>(find.byType(CarParkScreen, skipOffstage: false))
          .feed!
          .refresh();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Waze'));
      await tester.pumpAndSettle();
      expect(opened.single.queryParameters['ll'], '-33.710000,150.910000');
    });

    testWidgets('a map link that throws is reported, whichever app', (tester) async {
      await pump(tester, openLink: (uri) async => throw StateError('no handler'));
      await openHills(tester);
      await tester.tap(find.text('Directions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Google Maps'));
      await tester.pumpAndSettle();
      expect(find.text('Could not open the map.'), findsOneWidget);
    });

    testWidgets('leaving the page while choosing opens nothing', (tester) async {
      final opened = <Uri>[];
      await pump(tester, openLink: (uri) async {
        opened.add(uri);
        return true;
      });
      await openHills(tester);
      await tester.tap(find.text('Directions'));
      await tester.pumpAndSettle();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(find.text('Car park details'), findsNothing);
      expect(opened, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaving the choice of map app opens nothing', (tester) async {
      final opened = <Uri>[];
      await pump(tester, openLink: (uri) async {
        opened.add(uri);
        return true;
      });
      await openHills(tester);
      await tester.tap(find.text('Directions'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Waze'), findsNothing);
      expect(opened, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a car park with no location has no map or distance', (tester) async {
      facilities.add(_facility('3', 'Nowhere', 'Hornsby', '10', '1', latitude: '', longitude: ''));
      addTearDown(() => facilities.removeLast());
      await pump(tester);
      await _pick(tester, 'Hornsby');
      await tester.tap(find.text('Nowhere'));
      await tester.pumpAndSettle();
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.textContaining('not available'), findsWidgets);
    });

    testWidgets('retrying busy times shows that it is loading', (tester) async {
      var fail = true;
      final gate = Completer<void>();
      final client = MockClient((request) async {
        if (request.url.path.contains('history')) {
          if (fail) return http.Response('no', 500);
          await gate.future;
          return http.Response(history(request.url.queryParameters['eventdate']!), 200);
        }
        return http.Response(jsonEncode(facilities), 200);
      });
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await openHills(tester);
      expect(find.textContaining('Busy times are not available'), findsOneWidget);

      fail = false;
      await tester.tap(find.widgetWithText(TextButton, 'Retry'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.textContaining('Busy times are not available'), findsNothing);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(BusyBars), findsOneWidget);
    });

    testWidgets('busy times are kept, so reopening a car park asks again for nothing',
        (tester) async {
      final requests = <String>[];
      await pump(tester, requests: requests);
      await openHills(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openHills(tester);
      expect(find.byType(BusyBars), findsOneWidget);
      expect(requests.where((r) => r.contains('history')), hasLength(7));
    });

    testWidgets('leaving the page stops asking for busy times', (tester) async {
      final requests = <String>[];
      final gate = Completer<void>();
      final client = MockClient((request) async {
        if (request.url.path.contains('history')) {
          requests.add(request.url.toString());
          await gate.future;
          return http.Response(history(request.url.queryParameters['eventdate']!), 200);
        }
        return http.Response(jsonEncode(facilities), 200);
      });
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hills Showground'));
      await tester.pump();
      await tester.pump();
      expect(requests, hasLength(1));

      await tester.pageBack();
      await tester.pumpAndSettle();
      gate.complete();
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
    });

    testWidgets('the details follow a refresh', (tester) async {
      var occupied = '50';
      final client = MockClient((request) async {
        if (request.url.path.contains('history')) {
          return http.Response(history(request.url.queryParameters['eventdate']!), 200);
        }
        return http.Response(
          jsonEncode([_facility('1', 'Hills Showground', 'Castle Hill', '200', occupied)]),
          200,
        );
      });
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await openHills(tester);
      expect(find.text('150'), findsOneWidget);

      // Home refreshes while the details are open, as a retry or return would.
      occupied = '190';
      tester.widget<CarParkScreen>(find.byType(CarParkScreen, skipOffstage: false)).feed!.refresh();
      await tester.pumpAndSettle();
      expect(find.text('10'), findsOneWidget);
      expect(find.text('150'), findsNothing);
    });

    testWidgets('the map leaves touches to the page', (tester) async {
      await pump(tester);
      await openHills(tester);
      expect(
        find.ancestor(of: find.byType(FlutterMap), matching: find.byType(IgnorePointer)),
        findsWidgets,
      );
    });

    testWidgets('a map that cannot be opened is reported as a warning', (tester) async {
      await pump(tester, openLink: (uri) async => false);
      await openHills(tester);
      await tester.tap(find.text('Directions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Waze'));
      await tester.pumpAndSettle();
      expect(find.text('Could not open the map.'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('a card says that it opens the details', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester);
      final node = tester.getSemantics(find.byType(CarParkCard).first);
      expect(node.hintOverrides?.onTapHint, 'Show details');
      handle.dispose();
    });

    /// Like [pump], with the car park list in the test's hands.
    Future<void> pumpListed(
      WidgetTester tester,
      FutureOr<http.Response> Function() list,
    ) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = MockClient((request) async {
        if (request.url.path.contains('history')) {
          return http.Response(history(request.url.queryParameters['eventdate']!), 200);
        }
        return list();
      });
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
    }

    String listBody(String occupied) =>
        jsonEncode([_facility('1', 'Hills Showground', 'Castle Hill', '200', occupied)]);

    testWidgets('a failed refresh warns, keeps the readings and can be tried again',
        (tester) async {
      var fail = false;
      await pumpListed(tester, () => fail ? http.Response('no', 500) : http.Response(listBody('50'), 200));
      await openHills(tester);

      fail = true;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Could not refresh. Showing the last readings.'), findsOneWidget);
      expect(find.text('150'), findsOneWidget);
      // Not stuck on the spinner.
      expect(find.byTooltip('Refresh'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('the details opened during a refresh show that it is under way',
        (tester) async {
      var holding = false;
      final gate = Completer<void>();
      await pumpListed(tester, () async {
        if (holding) await gate.future;
        return http.Response(listBody('50'), 200);
      });
      holding = true;
      tester
          .widget<CarParkScreen>(find.byType(CarParkScreen, skipOffstage: false))
          .feed!
          .refresh();
      await tester.pump();
      await tester.tap(find.text('Hills Showground'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('Refreshing'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Refresh'), findsOneWidget);
    });

    testWidgets('a refresh that was overtaken does not end the spinner', (tester) async {
      final gates = <Completer<void>>[];
      var holding = false;
      var occupied = '50';
      await pumpListed(tester, () async {
        if (!holding) return http.Response(listBody(occupied), 200);
        final gate = Completer<void>();
        gates.add(gate);
        final body = listBody(occupied);
        await gate.future;
        return http.Response(body, 200);
      });
      await openHills(tester);

      holding = true;
      occupied = '100';
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();
      // Another refresh, from elsewhere, while the first is out.
      occupied = '190';
      tester
          .widget<CarParkScreen>(find.byType(CarParkScreen, skipOffstage: false))
          .feed!
          .refresh();
      await tester.pump();
      expect(gates, hasLength(2));

      // The first answer comes back, but it is out of date.
      gates[0].complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byTooltip('Refreshing'), findsOneWidget);

      gates[1].complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Refresh'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
    });

    testWidgets('a refresh tries again for busy times that could not be loaded',
        (tester) async {
      var historyWorks = false;
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = MockClient((request) async {
        if (request.url.path.contains('history')) {
          return historyWorks
              ? http.Response(history(request.url.queryParameters['eventdate']!), 200)
              : http.Response('no', 500);
        }
        return http.Response(jsonEncode(facilities), 200);
      });
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await openHills(tester);
      expect(find.textContaining('Busy times are not available'), findsOneWidget);

      historyWorks = true;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Busy times are not available'), findsNothing);
      expect(find.byType(BusyBars), findsOneWidget);
    });

    testWidgets('a refresh fills in busy times that had days missing', (tester) async {
      var historyCalls = 0;
      var failThird = true;
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = MockClient((request) async {
        if (request.url.path.contains('history')) {
          historyCalls++;
          if (failThird && historyCalls == 3) return http.Response('no', 500);
          return http.Response(history(request.url.queryParameters['eventdate']!), 200);
        }
        return http.Response(jsonEncode(facilities), 200);
      });
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await openHills(tester);
      // A graph, with a day missing.
      expect(find.byType(BusyBars), findsOneWidget);
      expect(historyCalls, 7);

      failThird = false;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      // Only the day that was missing is asked for: the others are kept.
      expect(historyCalls, 8);

      // Now it is whole, and a refresh leaves it.
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(historyCalls, 8);
    });

    testWidgets('a refresh during the position lookup measures again after it',
        (tester) async {
      final location = _SlowLocation();
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(
            client: MockClient((request) async => request.url.path.contains('history')
                ? http.Response(history(request.url.queryParameters['eventdate']!), 200)
                : http.Response(jsonEncode(facilities), 200)),
          ),
          locationService: location,
        ),
      ));
      // The Home page has its position, so that it lists the car park.
      await tester.pump();
      await location.succeed(tester);

      // The details ask again, and are still waiting when the button is used.
      await tester.tap(find.text('Hills Showground'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final before = location.requests;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();
      // Not over the lookup that is running.
      expect(location.requests, before);

      await location.succeed(tester);
      // It looks again once the first is done.
      expect(location.requests, before + 1);
      location._answer.complete((lat: -33.8, lng: 151.0));
      await tester.pumpAndSettle();
    });

    testWidgets('a refresh leaves busy times that loaded as they are', (tester) async {
      final requests = <String>[];
      await pump(tester, requests: requests);
      await openHills(tester);
      final before = requests.where((r) => r.contains('history')).length;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(requests.where((r) => r.contains('history')).length, before);
      expect(find.byType(BusyBars), findsOneWidget);
    });

    testWidgets('the refresh button reads the car park again', (tester) async {
      var occupied = '50';
      final gate = Completer<void>();
      var holding = false;
      var lists = 0;
      final client = MockClient((request) async {
        if (request.url.path.contains('history')) {
          return http.Response(history(request.url.queryParameters['eventdate']!), 200);
        }
        lists++;
        if (holding) await gate.future;
        return http.Response(
          jsonEncode([_facility('1', 'Hills Showground', 'Castle Hill', '200', occupied)]),
          200,
        );
      });
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await openHills(tester);
      expect(find.text('150'), findsOneWidget);
      expect(lists, 1);

      // Opposite the name.
      final button = find.byTooltip('Refresh');
      expect(button, findsOneWidget);
      expect(tester.getTopRight(button).dx, greaterThan(tester.getTopRight(find.text('Hills Showground')).dx));
      expect(tester.getTopLeft(button).dy, lessThan(tester.getTopLeft(find.text('Castle Hill').last).dy + 40));

      occupied = '190';
      holding = true;
      await tester.tap(button);
      await tester.pump();
      expect(lists, 2);
      expect(find.byTooltip('Refreshing'), findsOneWidget);
      expect(tester
          .widget<IconButton>(find.ancestor(
            of: find.byType(CircularProgressIndicator),
            matching: find.byType(IconButton),
          ))
          .onPressed, isNull);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Refresh'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
    });

    testWidgets('unknown availability fits a narrow screen', (tester) async {
      final client = MockClient((request) async {
        if (request.url.path.contains('history')) return http.Response('no', 500);
        return http.Response(
          jsonEncode([
            _facility('1', 'Hills Showground', 'Castle Hill', '200', 'x'),
          ]),
          200,
        );
      });
      tester.view.physicalSize = const Size(320, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MainScreen(
          themeSetting: ThemeSetting(),
          api: CarParkApi(client: client),
          locationService: _FakeLocation(),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hills Showground'));
      await tester.pumpAndSettle();
      expect(find.text('Unknown'), findsWidgets);
      expect(tester.takeException(), isNull);
      // On one line.
      expect(tester.getSize(find.text('Unknown').last).height, lessThan(80));
    });

    testWidgets('details fit a small screen with large text', (tester) async {
      await pump(tester);
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpAndSettle();
      await openHills(tester);
      await tester.scrollUntilVisible(find.byType(TabBar), 200);
      expect(tester.takeException(), isNull);
    });
  });

  group('the feed', () {
    test('says when it is loading, and only for the latest request', () async {
      final gates = <Completer<void>>[];
      final feed = CarParkFeed(CarParkApi(
        client: MockClient((request) async {
          final gate = Completer<void>();
          gates.add(gate);
          await gate.future;
          return http.Response(jsonEncode([_facility('1', 'A', 'S', '10', '1')]), 200);
        }),
      ));
      final changes = <bool>[];
      feed.loading.addListener(() => changes.add(feed.loading.value));
      expect(feed.loading.value, isFalse);

      feed.latest.ignore();
      expect(changes, [true]);
      feed.refresh();
      expect(changes, [true]);
      await Future<void>.delayed(Duration.zero);
      expect(gates, hasLength(2));

      // The first was overtaken, so its answer changes nothing.
      gates[0].complete();
      await Future<void>.delayed(Duration.zero);
      expect(feed.loading.value, isTrue);
      expect(feed.lastData, isNull);

      gates[1].complete();
      await Future<void>.delayed(Duration.zero);
      expect(changes, [true, false]);
      // The data is there when the listener hears.
      expect(feed.lastData, isNotNull);
    });
  });

  group('busy times', () {
    OccupancyReading at(DateTime time, int occupied) =>
        OccupancyReading(time: time, occupied: occupied);

    test('average the share of spaces taken by weekday and hour', () {
      // 2024-11-25 was a Monday.
      final times = BusyTimes.from([
        at(DateTime(2024, 11, 25, 8), 50),
        at(DateTime(2024, 11, 25, 8, 30), 100),
        at(DateTime(2024, 11, 26, 8), 25),
        at(DateTime(2024, 11, 26, 14), 200), // more than the spaces
      ], spots: 100);

      final monday = times.byWeekdayHour[0];
      final tuesday = times.byWeekdayHour[1];
      expect(monday[8], closeTo(0.75, 1e-9));
      expect(monday[3], isNull);
      expect(tuesday[8], closeTo(0.25, 1e-9));
      expect(tuesday[14], 1.0);
      expect(times.byWeekdayHour[2].every((v) => v == null), isTrue);
      expect(times.hasData, isTrue);
      expect(BusyTimes.busiest(tuesday), 14);
      expect(BusyTimes.quietest(tuesday), 8);
    });

    test('have nothing to show without readings', () {
      final times = BusyTimes.from(const [], spots: 100);
      expect(times.hasData, isFalse);
      expect(BusyTimes.busiest(times.byWeekdayHour[0]), isNull);
      expect(BusyTimes.from([at(DateTime(2024, 11, 25, 8), 5)], spots: 0).hasData, isFalse);
    });

    test('are read from a list, or an object holding one, skipping bad entries', () {
      final entry = {
        'MessageDate': '2024-11-25T08:00:00',
        'occupancy': {'total': '12'},
      };
      for (final body in [
        jsonEncode([
          entry,
          {
            'MessageDate': 'x',
            'occupancy': {'total': '1'},
          },
          'junk',
        ]),
        jsonEncode({
          'history': [entry],
          'facility_id': '1',
        }),
      ]) {
        final readings = CarParkApi.parseHistory(body);
        expect(readings, hasLength(1));
        expect(readings.single.occupied, 12);
        expect(readings.single.time, DateTime(2024, 11, 25, 8));
      }
      expect(() => CarParkApi.parseHistory('3'), throwsFormatException);
    });

    test('a request that may prompt waits for one that may not', () async {
      final location = _SlowLocation();
      final lookup = LocationLookup(location);
      final quiet = lookup.find(askPermission: false);
      final prompting = lookup.find();
      expect(location.requests, 1);

      location._answer.complete((lat: -33.8, lng: 151.0));
      // The next request is to be answered separately.
      location._answer = Completer();
      await quiet;
      await Future<void>.delayed(Duration.zero);
      // Now it has its own request, which may prompt.
      expect(location.requests, 2);
      location._answer.complete((lat: -33.9, lng: 151.1));
      expect((await prompting).origin, (lat: -33.9, lng: 151.1));
    });

    test('a distance just under a kilometre is not "1000 m"', () {
      expect(formatDistance(850), '850 m');
      expect(formatDistance(999.4), '999 m');
      expect(formatDistance(999.7), '1.0 km');
      expect(formatDistance(12345), '12.3 km');
    });

    test('NSW time is ten hours ahead, and eleven in daylight saving', () {
      expect(nswTime(DateTime.utc(2024, 7, 1, 0)), DateTime(2024, 7, 1, 10));
      expect(nswTime(DateTime.utc(2024, 12, 1, 23)), DateTime(2024, 12, 2, 10));
      // Daylight saving began at 2 am on Sunday 6 October 2024.
      expect(nswTime(DateTime.utc(2024, 10, 5, 15, 59)), DateTime(2024, 10, 6, 1, 59));
      expect(nswTime(DateTime.utc(2024, 10, 5, 16)), DateTime(2024, 10, 6, 3));
      // It ended at 3 am (daylight time) on Sunday 6 April 2025.
      expect(nswTime(DateTime.utc(2025, 4, 5, 15, 59)), DateTime(2025, 4, 6, 2, 59));
      expect(nswTime(DateTime.utc(2025, 4, 5, 16)), DateTime(2025, 4, 6, 2));
      // Not tied to the year's start.
      expect(nswTime(DateTime.utc(2024, 12, 31, 14, 30)), DateTime(2025, 1, 1, 1, 30));
    });

    test('history stops asking for more days once the budget is used', () async {
      var calls = 0;
      final api = CarParkApi(
        client: MockClient((request) async {
          calls++;
          return http.Response(
            jsonEncode([
              {
                'MessageDate': '2024-11-25T08:00:00',
                'occupancy': {'total': '5'},
              },
            ]),
            200,
          );
        }),
      );
      final readings = await api.fetchRecentHistory('1', budget: Duration.zero);
      expect(calls, 1);
      expect(readings, hasLength(1));
    });

    test('overlapping requests for busy times share one run', () async {
      var calls = 0;
      final gate = Completer<void>();
      final client = MockClient((request) async {
        calls++;
        await gate.future;
        return http.Response(
          jsonEncode([
            {
              'MessageDate': '2024-11-25T08:00:00',
              'occupancy': {'total': '5'},
            },
          ]),
          200,
        );
      });
      final feed = CarParkFeed(CarParkApi(client: client));
      final carPark = CarPark.fromJson(_facility('1', 'Hills Showground', 'Castle Hill', '200', '50'));
      var firstGone = false;
      final first = feed.busyTimes(carPark, isCancelled: () => firstGone);
      final second = feed.busyTimes(carPark, isCancelled: () => false);
      firstGone = true;
      gate.complete();
      // The first no longer wants it, but the second does.
      expect(await second, same(await first));
      expect(calls, 7);
      expect(firstGone, isTrue);
    });

    test('a shared run stops once nobody wants it', () async {
      var calls = 0;
      final api = CarParkApi(
        client: MockClient((request) async {
          calls++;
          return http.Response(
            jsonEncode([
              {
                'MessageDate': '2024-11-25T08:00:00',
                'occupancy': {'total': '5'},
              },
            ]),
            200,
          );
        }),
      );
      final feed = CarParkFeed(api);
      final carPark = CarPark.fromJson(_facility('1', 'Hills Showground', 'Castle Hill', '200', '50'));
      final first = feed.busyTimes(carPark, isCancelled: () => true);
      final second = feed.busyTimes(carPark, isCancelled: () => true);
      await expectLater(first, throwsA(isA<CarParkApiException>()));
      await expectLater(second, throwsA(isA<CarParkApiException>()));
      expect(calls, 0);
    });

    /// A feed whose service gives a reading of [occupied] for any day, and
    /// notes the dates it was asked for. [fail] makes it answer with an error.
    ({CarParkFeed Function(DateTime today) feed, List<String> asked, void Function(bool) fail})
        keptHistory({int occupied = 50, Set<String> noReadingsOn = const {}}) {
      final asked = <String>[];
      var failing = false;
      final client = MockClient((request) async {
        final date = request.url.queryParameters['eventdate']!;
        asked.add(date);
        if (failing) return http.Response('no', 500);
        return http.Response(
          jsonEncode(noReadingsOn.contains(date)
              ? []
              : [
                  {'MessageDate': '${date}T08:00:00', 'occupancy': {'total': '$occupied'}},
                  {'MessageDate': '${date}T08:30:00', 'occupancy': {'total': '${occupied + 10}'}},
                ]),
          200,
        );
      });
      return (
        feed: (today) => CarParkFeed(CarParkApi(client: client), clock: () => today),
        asked: asked,
        fail: (value) => failing = value,
      );
    }

    final hills = CarPark.fromJson(_facility('1', 'Hills Showground', 'Castle Hill', '200', '50'));
    // Midday, so that the past 7 days (18 to 24 Nov) ended long enough ago to be saved.
    final monday = DateTime(2024, 11, 25, 12);

    test('days are kept on the device, so a restart asks for none', () async {
      final service = keptHistory();
      final first = await service.feed(monday).busyTimes(hills);
      expect(service.asked, hasLength(7));
      expect(first.complete, isTrue);

      // A new feed, as after the app is closed and opened, with the same storage.
      final again = await service.feed(monday).busyTimes(hills);
      expect(service.asked, hasLength(7));
      expect(again.byWeekdayHour, first.byWeekdayHour);
      expect(again.complete, isTrue);
    });

    test('the next day asks for that one day only', () async {
      final service = keptHistory();
      await service.feed(monday).busyTimes(hills);
      service.asked.clear();

      final next = await service.feed(DateTime(2024, 11, 26, 12)).busyTimes(hills);
      expect(service.asked, ['2024-11-25']);
      expect(next.complete, isTrue);
      // All 7 weekdays have a day, none of them twice.
      expect(next.byWeekdayHour.where((day) => day[8] != null), hasLength(7));
    });

    test('a day that has only just ended is shown but not saved until it has settled', () async {
      // 00:30: yesterday ended half an hour ago, and may be reported in part.
      final early = DateTime(2024, 11, 25, 0, 30);
      final service = keptHistory();
      final times = await service.feed(early).busyTimes(hills);
      expect(times.hasData, isTrue);
      expect(service.asked, hasLength(7));
      final store = HistoryStore();
      final saved = await store.load('1', CarParkApi.pastDays(7, early));
      expect(saved.keys, isNot(contains(DateTime(2024, 11, 24))), reason: 'yesterday');
      expect(saved, hasLength(6), reason: 'the days before it');

      // At 03:00 it has settled, and is asked for once more and saved.
      service.asked.clear();
      await service.feed(DateTime(2024, 11, 25, 3)).busyTimes(hills);
      expect(service.asked, ['2024-11-24']);
      expect(await store.load('1', CarParkApi.pastDays(7, early)), hasLength(7));
    });

    test('days are saved together, and none waits for the cleanup of old ones', () async {
      final service = keptHistory();
      final store = HistoryStore();
      // Old days of this car park and another, which the cleanup deletes.
      for (final facility in ['1', '2']) {
        await store.save(facility, DaySummary.fromReadings(DateTime(2024, 1, 1), [
          OccupancyReading(time: DateTime(2024, 1, 1, 8), occupied: 5),
        ]));
      }
      await service.feed(monday).busyTimes(hills);
      await pumpEventQueue(); // the cleanup runs beside the request
      expect(await store.load('1', [DateTime(2024, 1, 1)]), isEmpty);
      expect(await store.load('2', [DateTime(2024, 1, 1)]), isEmpty);
      expect(await store.load('1', CarParkApi.pastDays(7, monday)), hasLength(7));
    });

    test('the days of one car park are not used for another', () async {
      final service = keptHistory();
      await service.feed(monday).busyTimes(hills);
      final other = CarPark.fromJson(_facility('2', 'Ashfield', 'Ashfield', '200', '50'));
      service.asked.clear();
      await service.feed(monday).busyTimes(other);
      expect(service.asked, hasLength(7));
    });

    test('a day with no readings is not kept, so it is asked for again', () async {
      final service = keptHistory(noReadingsOn: {'2024-11-20'});
      final first = await service.feed(monday).busyTimes(hills);
      expect(service.asked, hasLength(7));
      expect(first.hasData, isTrue);
      service.asked.clear();

      await service.feed(monday).busyTimes(hills);
      expect(service.asked, ['2024-11-20']);
    });

    test('with some days kept, a failure shows them, and without any it is an error', () async {
      final service = keptHistory();
      // Nothing kept, and the service is down.
      service.fail(true);
      await expectLater(
        service.feed(monday).busyTimes(hills),
        throwsA(isA<CarParkApiException>()),
      );
      service.fail(false);
      await service.feed(monday).busyTimes(hills);
      service.asked.clear();

      // The next day, with the service down: the 6 kept days show.
      service.fail(true);
      final times = await service.feed(DateTime(2024, 11, 26, 12)).busyTimes(hills);
      expect(times.hasData, isTrue);
      expect(times.complete, isFalse);
      expect(service.asked, ['2024-11-25'], reason: 'it stops at the first failure');
      expect(times.byWeekdayHour.where((day) => day[8] != null), hasLength(6));

      // Asked again when the service is back, and then whole.
      service.fail(false);
      final whole = await service.feed(DateTime(2024, 11, 26, 12)).busyTimes(hills);
      expect(whole.complete, isTrue);
      expect(whole.byWeekdayHour.where((day) => day[8] != null), hasLength(7));
    });

    test('days older than the past 7 are deleted', () async {
      final service = keptHistory();
      await service.feed(monday).busyTimes(hills);
      final store = HistoryStore();
      expect(await store.load('1', CarParkApi.pastDays(7, monday)), hasLength(7));

      // Ten days on, the first days are out of range, and are deleted.
      await service.feed(DateTime(2024, 12, 5, 12)).busyTimes(hills);
      await pumpEventQueue(); // the cleanup runs beside the request
      expect(await store.load('1', CarParkApi.pastDays(7, monday)), isEmpty);
      expect(await store.load('1', CarParkApi.pastDays(7, DateTime(2024, 12, 5))), hasLength(7));
    });

    test('deleting old days leaves everything else saved', () async {
      final prefs = SharedPreferencesAsync();
      await prefs.setStringList('favourite_car_parks', ['1', '2']);
      await prefs.setString('theme_mode', 'dark');
      final store = HistoryStore();
      await store.save('1', DaySummary.fromReadings(DateTime(2024, 1, 1), [
        OccupancyReading(time: DateTime(2024, 1, 1, 8), occupied: 5),
      ]));
      await store.forgetBefore(DateTime(2024, 6, 1));
      expect(await store.load('1', [DateTime(2024, 1, 1)]), isEmpty);
      expect(await prefs.getStringList('favourite_car_parks'), ['1', '2']);
      expect(await prefs.getString('theme_mode'), 'dark');
    });

    test('busy times still load when the device storage fails', () async {
      final storage = _FlakyStorage()
        ..failReads = true
        ..failWrites = true;
      SharedPreferencesAsyncPlatform.instance = storage;
      final service = keptHistory();
      final times = await service.feed(monday).busyTimes(hills);
      expect(times.hasData, isTrue);
      expect(times.complete, isTrue);
      expect(service.asked, hasLength(7));
      // Nothing was kept, so a new feed asks again, and still works.
      final again = await service.feed(monday).busyTimes(hills);
      expect(again.hasData, isTrue);
      expect(service.asked, hasLength(14));
    });

    test('a saved day that cannot be read is asked for again', () async {
      final prefs = SharedPreferencesAsync();
      for (final bad in ['not json', '{}', '{"date":"2024-11-24","sums":[1],"counts":[1]}', '[]']) {
        await prefs.setString('history.1.2024-11-24', bad);
        final service = keptHistory();
        await service.feed(monday).busyTimes(hills);
        expect(service.asked, contains('2024-11-24'), reason: bad);
      }
    });

    test('a day summed by hour gives the same busy times as its readings', () {
      final readings = [
        at(DateTime(2024, 11, 25, 8), 50),
        at(DateTime(2024, 11, 25, 8, 30), 100),
        at(DateTime(2024, 11, 25, 17), 20),
        at(DateTime(2024, 11, 26, 8), 25),
      ];
      final byReadings = BusyTimes.from(readings, spots: 200);
      final byDays = BusyTimes.fromDays([
        DaySummary.fromReadings(DateTime(2024, 11, 25), readings.take(3)),
        DaySummary.fromReadings(DateTime(2024, 11, 26), readings.skip(3)),
      ], spots: 200);
      for (var d = 0; d < 7; d++) {
        for (var h = 0; h < 24; h++) {
          expect(byDays.byWeekdayHour[d][h], byReadings.byWeekdayHour[d][h], reason: '$d $h');
        }
      }
      // Without spaces, or readings, there is nothing.
      expect(BusyTimes.fromDays(const [], spots: 100).hasData, isFalse);
      expect(BusyTimes.fromDays([DaySummary.fromReadings(DateTime(2024, 11, 25), readings)], spots: 0).hasData, isFalse);
    });

    test('a reading below none is counted as none, so the day is read back', () async {
      final day = DaySummary.fromReadings(DateTime(2024, 11, 25), [
        at(DateTime(2024, 11, 25, 8), -5),
        at(DateTime(2024, 11, 25, 8, 30), 40),
      ]);
      expect(day.sums[8], 40);
      expect(day.counts[8], 2);
      // As BusyTimes.from takes it: an hour of -5 and 40 is 0 and 40.
      final byReadings = BusyTimes.from([
        at(DateTime(2024, 11, 25, 8), -5),
        at(DateTime(2024, 11, 25, 8, 30), 40),
      ], spots: 100);
      expect(BusyTimes.fromDays([day], spots: 100).byWeekdayHour[0][8], byReadings.byWeekdayHour[0][8]);
      // And it is saved and loaded.
      final store = HistoryStore();
      await store.save('1', day);
      expect(await store.load('1', [DateTime(2024, 11, 25)]), hasLength(1));
    });

    test('deleting old days leaves other keys under the same prefix alone', () async {
      final prefs = SharedPreferencesAsync();
      await prefs.setString('history.version', '1');
      await prefs.setString('history.1.not-a-date', 'x');
      // Ends in ten characters that sort before the limit, as a date would.
      await prefs.setString('history.1.0000000000', 'y');
      await prefs.setString('history.1.2024-01-01', '{}');
      await HistoryStore().forgetBefore(DateTime(2024, 6, 1));
      expect(await prefs.getString('history.version'), '1');
      expect(await prefs.getString('history.1.not-a-date'), 'x');
      expect(await prefs.getString('history.1.0000000000'), 'y');
      expect(await prefs.getString('history.1.2024-01-01'), isNull, reason: 'a day, and old');
    });

    test('a day is saved as a few hundred bytes and read back as it was', () {
      final day = DaySummary.fromReadings(DateTime(2024, 11, 25), [
        for (var i = 0; i < 1500; i++) at(DateTime(2024, 11, 25, i % 24, i % 60), i % 120),
      ]);
      final saved = jsonEncode(day.toJson());
      expect(saved.length, lessThan(600), reason: '1500 readings, one line');
      final back = DaySummary.tryFromJson(jsonDecode(saved))!;
      expect(back.date, DateTime(2024, 11, 25));
      expect(back.sums, day.sums);
      expect(back.counts, day.counts);
      expect(DaySummary.tryFromJson({'date': 'x', 'sums': day.sums, 'counts': day.counts}), isNull);
      expect(DaySummary.tryFromJson({'date': '2024-11-25', 'sums': day.sums, 'counts': [-1, ...day.counts.skip(1)]}), isNull);
      expect(DaySummary.tryFromJson('text'), isNull);
    });

    test('busy times with days missing are not kept', () async {
      var calls = 0;
      var failDay3 = true;
      final client = MockClient((request) async {
        calls++;
        if (failDay3 && calls == 3) return http.Response('no', 500);
        return http.Response(
          jsonEncode([
            {
              'MessageDate': '2024-11-25T08:00:00',
              'occupancy': {'total': '5'},
            },
          ]),
          200,
        );
      });
      final feed = CarParkFeed(CarParkApi(client: client));
      final carPark = CarPark.fromJson(_facility('1', 'Hills Showground', 'Castle Hill', '200', '50'));
      await feed.busyTimes(carPark);
      expect(calls, 7);
      failDay3 = false;
      await feed.busyTimes(carPark);
      // Asked again, for the one day that was missing, and this time kept.
      expect(calls, 8);
      await feed.busyTimes(carPark);
      expect(calls, 8);
    });

    test('history asks for the days before the date in NSW', () async {
      final dates = <String>[];
      final api = CarParkApi(
        client: MockClient((request) async {
          dates.add(request.url.queryParameters['eventdate']!);
          return http.Response(
            jsonEncode([
              {
                'MessageDate': '2024-11-25T08:00:00',
                'occupancy': {'total': '5'},
              },
            ]),
            200,
          );
        }),
      );
      await api.fetchRecentHistory('1', days: 3, today: DateTime(2024, 3, 2));
      expect(dates, ['2024-03-01', '2024-02-29', '2024-02-28']);
    });

    test('a time with a zone written after a space is still read', () {
      for (final stamp in [
        '2024-11-25 08:00:00 +1000',
        '2024-11-25 08:00:00 Z',
        '2024-11-25T08:00:00+10',
        '2024-11-25T08:00:00-05',
        '2024-11-25T08:00:00.500+10:00',
        '2024-11-25T08:00z',
      ]) {
        final readings = CarParkApi.parseHistory(jsonEncode([
          {
            'MessageDate': stamp,
            'occupancy': {'total': '1'},
          },
        ]));
        expect(readings.single.time.hour, 8, reason: stamp);
        expect(readings.single.time.day, 25, reason: stamp);
      }
    });

    test('a bar at 90% full has the colour of a card with 10% free', () {
      expect(CarPark.levelForFull(0.9), SpaceLevel.limited);
      expect(CarPark.levelForFull(0.91), SpaceLevel.scarce);
      expect(CarPark.levelForFull(0.5), SpaceLevel.limited);
      expect(CarPark.levelForFull(0.49), SpaceLevel.plenty);
    });

    test('a reading on its own is read', () {
      final readings = CarParkApi.parseHistory(
        jsonEncode({
          'MessageDate': '2024-11-25T08:00:00',
          'occupancy': {'total': '12'},
        }),
      );
      expect(readings.single.occupied, 12);
    });

    test('times keep the car park\'s clock, whatever zone they are marked with', () {
      for (final stamp in ['2024-11-25T08:00:00Z', '2024-11-25T08:00:00+11:00', '2024-11-25 08:00:00']) {
        final readings = CarParkApi.parseHistory(jsonEncode([
          {
            'MessageDate': stamp,
            'occupancy': {'total': '1'},
          },
        ]));
        expect(readings.single.time, DateTime(2024, 11, 25, 8), reason: stamp);
      }
    });

    test('history carries on past a day lost to a network error', () async {
      var calls = 0;
      final api = CarParkApi(
        client: MockClient((request) async {
          calls++;
          if (calls == 4) throw http.ClientException('connection lost');
          return http.Response(
            jsonEncode([
              {
                'MessageDate': '2024-11-25T08:00:00',
                'occupancy': {'total': '5'},
              },
            ]),
            200,
          );
        }),
      );
      expect(await api.fetchRecentHistory('1'), hasLength(6));
    });

    test('a network error on the first day is an API exception', () async {
      final api = CarParkApi(
        client: MockClient((request) async => throw http.ClientException('no signal')),
      );
      await expectLater(api.fetchRecentHistory('1'), throwsA(isA<CarParkApiException>()));
    });

    test('history stops once it is cancelled', () async {
      var calls = 0;
      var cancelled = false;
      final api = CarParkApi(
        client: MockClient((request) async {
          calls++;
          cancelled = true;
          return http.Response(
            jsonEncode([
              {
                'MessageDate': '2024-11-25T08:00:00',
                'occupancy': {'total': '5'},
              },
            ]),
            200,
          );
        }),
      );
      await expectLater(
        api.fetchRecentHistory('1', isCancelled: () => cancelled),
        throwsA(isA<CarParkApiException>()),
      );
      expect(calls, 1);
    });

    test('requests for the position share one answer while it is running', () async {
      final location = _SlowLocation();
      final lookup = LocationLookup(location);
      final first = lookup.find();
      final second = lookup.find(askPermission: false);
      expect(location.requests, 1);

      location._answer.complete((lat: -33.8, lng: 151.0));
      expect((await first).origin, (lat: -33.8, lng: 151.0));
      expect((await second).origin, (lat: -33.8, lng: 151.0));

      // A later request is a new one.
      location._answer = Completer();
      final third = lookup.find();
      expect(location.requests, 2);
      location._answer.completeError(LocationException('Denied.'));
      expect((await third).error, 'Denied.');
    });

    test('history is unavailable if the first day fails, but a later gap is skipped', () async {
      var calls = 0;
      final api = CarParkApi(
        client: MockClient((request) async {
          calls++;
          return calls == 3
              ? http.Response('no', 500)
              : http.Response(
                  jsonEncode([
                    {
                      'MessageDate': '2024-11-25T08:00:00',
                      'occupancy': {'total': '5'},
                    },
                  ]),
                  200,
                );
        }),
      );
      expect(await api.fetchRecentHistory('1'), hasLength(6));

      final broken = CarParkApi(
        client: MockClient((request) async {
          calls++;
          return http.Response('no', 404);
        }),
      );
      calls = 0;
      await expectLater(broken.fetchRecentHistory('1'), throwsA(isA<CarParkApiException>()));
      expect(calls, 1);
    });
  });

  group('the car park API', () {
    // The proxy holds the TfNSW key, so the app sends none, and asks only the
    // proxy: a key or another host in a request would be a leak or a regression.
    void expectViaProxy(http.Request request) {
      expect(request.url.scheme, 'https');
      expect(request.url.host, 'api.parkandridemate.com');
      final names = request.headers.keys.map((name) => name.toLowerCase());
      expect(names, isNot(contains('authorization')));
      expect(request.url.toString().toLowerCase(), isNot(contains('apikey')));
    }

    test('asks for the car parks through the proxy, without a key', () async {
      final requests = <http.Request>[];
      final api = CarParkApi(
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode([_facility('1', 'A', 'S', '10', '1')]), 200);
        }),
      );
      expect(await api.fetchAll(), hasLength(1));
      expect(requests, hasLength(1));
      expectViaProxy(requests.single);
      expect(requests.single.url.path, '/v1/carpark/full-list');
    });

    test('asks for a day of history through the proxy, without a key', () async {
      final requests = <http.Request>[];
      final api = CarParkApi(
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('[]', 200);
        }),
      );
      await api.fetchHistory('486', DateTime(2026, 12, 5));
      expect(requests, hasLength(1));
      expectViaProxy(requests.single);
      expect(requests.single.url.path, '/v1/carpark/history');
      expect(requests.single.url.queryParameters, {'facility': '486', 'eventdate': '2026-12-05'});
    });

    test('no signal is reported in plain words, not as the raw error', () async {
      for (final error in [
        http.ClientException("SocketException: Failed host lookup: 'api.parkandridemate.com'"),
        const SocketException('Network is unreachable'),
      ]) {
        final api = CarParkApi(client: MockClient((request) async => throw error));
        await expectLater(
          api.fetchAll(),
          throwsA(isA<CarParkApiException>().having(
            (e) => e.message,
            'message',
            allOf(contains('Check your connection'), isNot(contains('Socket')), isNot(contains('host'))),
          )),
        );
      }
    });

    test('a reply that is not the list of car parks is not readable', () async {
      for (final body in [
        '<html><body>Error 1016</body></html>',
        '{"error": "nope"}',
        '[1, 2]',
        '',
      ]) {
        final api = CarParkApi(client: MockClient((request) async => http.Response(body, 200)));
        await expectLater(
          api.fetchAll(),
          throwsA(isA<CarParkApiException>().having(
            (e) => e.message,
            'message',
            allOf(contains('not readable'), isNot(contains('subtype')), isNot(contains('Format'))),
          )),
          reason: body,
        );
      }
    });

    test('a busy or unavailable service says to try again', () async {
      final messages = <int, Matcher>{
        429: allOf(contains('busy'), contains('try again')),
        500: allOf(contains('unavailable'), contains('try again')),
        502: allOf(contains('unavailable'), contains('502')),
        503: allOf(contains('unavailable'), contains('try again')),
      };
      for (final MapEntry(key: status, value: matcher) in messages.entries) {
        final api = CarParkApi(client: MockClient((request) async => http.Response('', status)));
        await expectLater(
          api.fetchAll(),
          throwsA(isA<CarParkApiException>().having((e) => e.message, 'message', matcher)),
          reason: '$status',
        );
      }
    });

    test('history failures are in plain words too', () async {
      final messages = <int, Matcher>{
        403: contains('refused'),
        429: allOf(contains('busy'), contains('try again')),
        502: allOf(contains('unavailable'), contains('try again')),
        404: equals('Car Park history returned 404.'),
      };
      for (final MapEntry(key: status, value: matcher) in messages.entries) {
        final api = CarParkApi(client: MockClient((request) async => http.Response('', status)));
        await expectLater(
          api.fetchHistory('1', DateTime(2026, 12, 5)),
          throwsA(isA<CarParkApiException>().having((e) => e.message, 'message', matcher)),
          reason: '$status',
        );
      }
      // A reply that is not readable, whatever is wrong with it.
      for (final body in ['<html>Error</html>', '"text"', '']) {
        final api = CarParkApi(client: MockClient((request) async => http.Response(body, 200)));
        await expectLater(
          api.fetchHistory('1', DateTime(2026, 12, 5)),
          throwsA(isA<CarParkApiException>().having((e) => e.message, 'message', contains('not readable'))),
          reason: body,
        );
      }
      // A reply with no readings in it is readable: there is just nothing.
      final empty = CarParkApi(client: MockClient((request) async => http.Response('{"x": 1}', 200)));
      expect(await empty.fetchHistory('1', DateTime(2026, 12, 5)), isEmpty);
    });

    test('a refusal is reported without mentioning a key', () async {
      final api = CarParkApi(client: MockClient((request) async => http.Response('', 403)));
      await expectLater(
        api.fetchAll(),
        throwsA(isA<CarParkApiException>().having(
          (error) => error.message.toLowerCase(),
          'message',
          allOf(contains('403'), isNot(contains('key'))),
        )),
      );
    });

    test('reads a day of history as the real service returns it', () {
      // Two readings from a real reply (Ashfield, 2026-12-05), trimmed.
      const reply = '''[
        {"tsn": "213110", "time": "849744151", "spots": "228",
         "zones": [{"spots": "228", "zone_id": "1", "zone_name": "MainArea", "parent_zone_id": "0",
           "occupancy": {"loop": "19", "total": null, "monthlies": "0", "open_gate": null, "transients": "63"}}],
         "ParkID": 1,
         "location": {"suburb": "Ashfield", "address": "Brown Street", "latitude": "-33.888104", "longitude": "151.126577"},
         "occupancy": {"loop": null, "total": "19", "monthlies": "0", "open_gate": "0", "transients": "66"},
         "MessageDate": "2026-12-05T00:02:31", "facility_id": "486",
         "facility_name": "Park&Ride - Ashfield", "tfnsw_facility_id": "486"},
        {"tsn": "213110", "time": "849830038", "spots": "228", "zones": [], "ParkID": 1,
         "occupancy": {"loop": null, "total": "45", "monthlies": "0", "open_gate": "0", "transients": "89"},
         "MessageDate": "2026-12-05T23:53:58", "facility_id": "486",
         "facility_name": "Park&Ride - Ashfield", "tfnsw_facility_id": "486"}
      ]''';
      final readings = CarParkApi.parseHistory(reply);
      expect(readings.map((reading) => reading.time),
          [DateTime(2026, 12, 5, 0, 2, 31), DateTime(2026, 12, 5, 23, 53, 58)]);
      expect(readings.map((reading) => reading.occupied), [19, 45]);
    });
  });
}
