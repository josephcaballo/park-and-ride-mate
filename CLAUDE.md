# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project status

`park_and_ride_mate` (the Dart package; the folder is `park-and-ride-mate`) is a Flutter app called **Park&Ride Mate** (`appName` in `lib/brand.dart`, version 1.0.0+1, early development) that shows free spaces at Park&Ride car parks in New South Wales, using the Transport for NSW (TfNSW) Car Park API. A bottom navigation bar switches between Home (the car park screen), Favourites (marked car parks, in the user's order) and Settings (dark mode menu, about the app, its version, the privacy policy and a feedback link). See `README.md` for user-facing behaviour, setup and known limitations.

## Commands

- `flutter pub get` — install dependencies
- `flutter run` — run on a connected device/emulator (add `-d <device-id>`)
- `flutter analyze` — lint (uses `flutter_lints` via `analysis_options.yaml`; `build/` and the platform folders are excluded)
- `flutter test` — run all tests
- `flutter test test/widget_test.dart --plain-name "<test name>"` — run a single test
- `dart format <file>` — format. The existing code does not match the formatter's output, so `dart format .` rewrites most Dart files; do that only as a deliberate, separate change.

## Configuration

- The app holds no API key. Car park data comes from `https://api.parkandridemate.com` (`CarParkApi._host`), a Cloudflare Worker in the separate project `park-and-ride-mate-api` that keeps the TfNSW key, allows only `GET /v1/carpark/full-list` and `/v1/carpark/history`, and caches replies for 60 and 600 seconds. The app must never send a key or an `Authorization` header, and must not call TfNSW directly; tests check this. There is no `.env` (a local one from before can be deleted).

## Architecture

State is held in `StatefulWidget`s, with two `ChangeNotifier`s owned by `MainScreen` for what the pages share. There is no state management or routing package.

- `lib/main.dart` — loads the saved theme, then starts `MyApp`, which builds the light and dark `MaterialApp` (rebuilt when the choice changes) around `MainScreen`.
- `lib/brand.dart` — shared brand colours; `brandBlueOn(context)` for blue icons and text on the page.
- `lib/theme.dart` — `buildTheme`, the one deep purple seed in light and dark.
- `lib/services/theme_setting.dart` — `ThemeSetting`, the light/dark/system choice saved with `SharedPreferencesAsync`. `main` loads it before `runApp`, so Flutter's first frame has the right theme. The native launch screen (Android `styles.xml`, iOS LaunchScreen) follows the phone, which cannot be helped.
- `lib/screens/main_screen.dart` — the navigation bar and the pages in `SlidingPages`, so each keeps its state.
- `lib/screens/car_park_detail_screen.dart` — a car park in detail (opened by tapping a card with `showCarParkDetails`): `flutter_map` with OpenStreetMap tiles (no interaction, plus a blue "Directions" button, which asks for Google Maps or Waze with a sheet; both links only show the car park, written with fixed decimals, and are web links, so no manifest queries are needed. The link uses the car park as it is after the choice), spaces, last update, distance, and a tab for each day of the week (opening on today, NSW time), each showing a `BusyBars` graph of that day's hours from `BusyTimes.byWeekdayHour` (`lib/models/busy_times.dart`).
- `lib/widgets/car_park_map.dart` — `CarParkMap`, every car park (not only those listed) on an interactive map. The button opposite the summary swaps it with the list of cards, in the space above the footnote (the list is kept, with its scroll position); with nothing to mark, the list shows. The button is there even with no location or nothing nearby. Marks show free spaces in the card colours (the light ones in both themes); a tapped mark shows its `CarParkCard` below the map. With no search the map starts on the 10 km circle around the user (closer than the 20 km listed, which zooming out shows), with one on the car parks found, and with no location on all of them. A new search starts the map afresh. Until the user moves it, the map is placed again when it changes size (the keyboard closing), and always when the user has moved over 1 km (but a first position leaves alone a map already moved or with a mark tapped); a tapped mark is kept in view as its card opens. Car parks searched for are drawn over the rest (if none of them has a position, the map starts on all), nearer marks over farther ones, and their colours are checked for contrast. The hidden list gets its own `PrimaryScrollController`. On a short page the summary and footnote scroll above the map. The tiles and credit are shared with the details page (`lib/widgets/osm_map.dart`). Tiles of the area viewed can reveal roughly where the user is, which the privacy policy says.
- `lib/screens/settings_screen.dart` — the app description, version (`package_info_plus`) and a `mailto:` feedback link opened with `url_launcher`.
- `lib/screens/favourites_screen.dart` — the favourite car parks in a `ReorderableListView`.
- `lib/services/car_park_feed.dart` — `CarParkFeed`, the latest request shared by the pages, the last data fetched, and the busy times (kept in memory for 30 minutes).
- `lib/services/history_store.dart` — `HistoryStore`, past days of history per car park saved on the device with `SharedPreferencesAsync` (key `history.<facility>.<yyyy-MM-dd>`), as `DaySummary` (the day summed by hour, a few hundred bytes, not its ~1,500 readings). It never throws.
- `lib/services/favourites.dart` — `Favourites`, ordered facility ids saved with `SharedPreferencesAsync`.
- `lib/widgets/` — the car park card (with its favourite button), `CarParksView` (loading, error and refresh states), the centred message view, `ParkAndRideMateTile` (the whole picture in `assets/images/park_and_ride_mate.png`, which stands for the app's title on Settings, read as "Park and Ride Mate"; it is square, its blue is exactly `brandBlue`, and its white corners must fall outside the clip, which tests check) and `ParkAndRideMateLogo` (the two mates in `assets/images/park_and_ride_mate_icon.png`, drawn on `brandBlue` so it needs no tile, left of the title on Home, which is "Park&Ride" over the "MATE" pill (`assets/images/park_and_ride_mate_pill.png`, cut from the larger copy of the picture in `store-assets/feature-graphic-1024x500.png` with clear corners, so it looks as on Settings and stays sharp; cut it again if the picture changes); the title is one semantics label, "Park and Ride Mate"; the icon's background must stay exactly `brandBlue`, which a test checks), the snack bar warnings and `SlidingPages`.
- `lib/models/car_park.dart` — `CarPark` parsing and availability rules.
- `lib/services/car_park_api.dart` — one request to `/v1/carpark/full-list` on the proxy, limited to 20 seconds; drops facilities with no spaces.
- `lib/services/location_service.dart` — device position through `geolocator`, with a 15 second limit.
- `lib/services/route_service.dart` — driving estimates from the public OSRM demo server. Its call is commented out (see the TODO in the screen); only `TravelEstimate` is in use. Re-enabling it sends the user's location to that server.
- `lib/screens/car_park_screen.dart` — screen state plus the private widgets for the search box and distance line.

`MainScreen` requires `themeSetting` (as does `SettingsScreen`; `MyApp` creates one if not given) and accepts `api`, `locationService` and `openLink` for tests; `CarParkScreen` also accepts `routeService`. Without `favourites`, its cards have no favourite button.

## Behaviour to preserve

- Car park data and location load independently. Search must be usable while the location is loading or unavailable.
- With no search, only car parks within 20 km (straight-line) are listed, nearest first. Search covers every suburb and car park name at any distance.
- A failed location update keeps the last known position, shows a notice and offers a retry.
- Only one location request runs at a time. Automatic updates (picking a search, returning to the app, a refresh from Favourites) pass `askPermission: false`.
- The lifecycle hook is `onShow`, not `onResume`: closing a permission prompt also resumes the app, which could prompt again.
- Occupancy may be unknown (`occupied` and `available` are null). Never treat it as zero.
- A card gives the age of its reading ("Updated 5 minutes ago", "just now" under a minute, hours from an hour, days from a day), with the reading taken as NSW time (daylight saving allowed for, any zone dropped) and refreshed every 15 seconds. A reading more than 5 minutes ahead of the phone's clock shows its clock time instead. The details page gives the clock time (`CarParkCard.updatedAt`). Tests fix the time with `CarParkCard.clock`.
- `SpaceLevel` (green above 50% free, red below 10%, orange between) drives the card colours and labels. `Availability` follows the TfNSW formula and tells "Full" from "Almost Full".
- When height is short, only the search box stays fixed and everything else scrolls. The footnote sits at the bottom of Home and Favourites, and scrolls with the cards on a short page (`isShortPage`).
- The search box hint is just "Search" (requested wording), although suburbs and car park names are both searchable. The Home summary reads "3 car parks within 20 km" (no "of you", also requested); with an old position it says "of your last known location".
- Switching pages keeps each page's search and scroll position, but abandons a half-typed search. Hidden pages do not animate or respond to status bar taps or keyboard scrolling.
- Back returns to Home before it leaves the app.
- Changing pages slides them in the order of the navigation bar; there is no swipe gesture. A page being left cannot be used, a card held on it is put back, and with Reduce Motion on the pages change at once.
- Favourites are listed at any distance, in the order the user set, which is kept across restarts. New ones go to the end. Touching and holding a card moves it.
- A favourite missing from the data stays saved, in its place.
- Both pages show the same data, and refreshing either updates both. The cards stay on screen while it loads and if it fails (with a warning and retry), so each page keeps its place. The full-page error is only for when there is no data.
- A request overtaken by a newer one must not change any state.
- Colours that depend on the theme go through `Theme.brightnessOf(context)`: the card colours (`CarParkCard._colours`) and `brandBlueOn`. The app bars keep the brand blue in both modes. Tests check legibility (contrast) and that dark mode uses light-on-dark colours.
- The Settings menu uses the current radio API: `RadioGroup` around `RadioListTile`s, not `groupValue` on each tile.
- The privacy policy link is `privacyPolicyUrl` in `settings_screen.dart` (`https://parkandridemate.com/privacy-policy`). Both it and the feedback link go through `_openOrCopy`: if nothing opens the link, or opening it fails, the address is copied and the user is told.
- `docs/` is the website (`index.html`, the home page, and `privacy-policy.html`), deployed by hand to Cloudflare Pages at `https://parkandridemate.com`; Pages serves `privacy-policy.html` at `/privacy-policy`. The store listings link to the same address, so it must not change. Changing the policy means redeploying `docs/` (`npx wrangler pages deploy docs --project-name <the Pages project>`) as well as merging.
- The feedback address is `feedbackEmail` in `settings_screen.dart`. Build the `mailto:` query by hand: `Uri(queryParameters:)` turns spaces into `+`.
- If favourites cannot be read, a heart retries and only ever adds. A failed save is reported with a retry.

- Card tap opens the details; the heart and a touch-and-hold on Favourites must keep working. The details page follows refreshes (it looks the car park up again by id in the feed's latest data). Its refresh button, opposite the name, refreshes the feed (so both pages) and the distance, and shows a spinner while the feed's request is pending (`CarParkFeed.loading`, a `ValueListenable` that changes when the latest request starts and ends, so also if the page opened during one; the feed's own listeners hear only that a refresh started, so do not make it notify at the end); a failure is warned of by `MainScreen`. It also reloads the busy times if they failed or have days missing (`BusyTimes.complete`), and otherwise leaves them (kept for 30 minutes), and looks the position up again after a lookup already running.
- Busy times: the past 7 days hold one day for each weekday, so each weekday's graph is that one day, not an average over weeks. `CarParkFeed.busyTimes` keeps each car park's result in memory for 30 minutes (failures and results with days missing are not kept), and each past day on the device through `HistoryStore`: only the days not saved yet are asked for, so a first visit takes up to 7 requests, one a day after that, and none after a restart. A day is final once it is over, so a saved day is never asked for again, but it is saved only 2 hours after it ends (`CarParkFeed._settleTime`), since the service may report a day just ended in part (until then it is shown and asked for again). A day with no readings is not saved either. Days before the past 7 are deleted, once per run, beside the request. The saves are made together. `CarParkApi.fetchHistoryDays` (the feed's call; `fetchRecentHistory` is a thin wrapper over it that the tests of the budget, cancellation and error rules use) makes one history request per missing day, one at a time, and stops when the page is left (`isCancelled`). If the first fails the failure is thrown, unless some days are saved, which are then shown as an incomplete result (asking again tries the rest); later days that fail, including network errors, are skipped, and no more days are asked for after 20 seconds. `BusyTimes.fromDays` averages the hour sums, which differs from `BusyTimes.from` only where some readings in an hour exceed the spaces. The app saves nothing else about history, so the privacy policy's list of what is saved on the phone must be kept in step with this. Times are taken as the car park's own clock (any zone in them is dropped), and "today" is NSW time (`nswTime`), not the phone's. The history reply was checked against the live service on 2026-12-06: a list of about 1,500 readings a day, each with `MessageDate` and a top-level `occupancy.total` (the `loop` and `total` in each zone are different numbers, not used); `parseHistory` stays deliberately tolerant of other shapes.
- All pages look up the position through one `LocationLookup` (`lib/services/location_lookup.dart`), which shares the answer to a request already running, except that a request that may prompt waits for one that may not, and then runs. The details page asks with `askPermission: false`; only its Retry may prompt. The map is wrapped in `IgnorePointer` so that the page scrolls over it.

## Gotchas

- The error screen prints the exception's message as it is, so `CarParkApi` must turn every failure (no signal, an unreadable reply, a busy or unavailable service) into a `CarParkApiException` with plain words, never a raw `SocketException` or type error.
- API numbers arrive as strings. The feed has no accessible (disabled) parking field.
- `Autocomplete` recomputes suggestions only when the text changes, so tapping a box that shows the current pick clears it.
- A `Future` that may fail before `FutureBuilder` listens needs `..ignore()`.
- `setState` callbacks must not return a `Future`; use a block body.
- A page learns it has been left from `PageShown.of`, at once. `Visibility.of` stays true until it has slid out of view.
- Hidden pages get a different `PrimaryScrollController`, not `PrimaryScrollController.none`, which rebuilds the list and loses its scroll position.
- Each page sits in its own `Overlay`, so that search suggestions and dragged cards stay above the navigation bar and are hidden with their page.
- The `ValueKey` on the results `Expanded` keeps the list's scroll position when the layout turns compact or back.
- `Favourites` ignores changes until it has read the saved list, so that it cannot overwrite it. Concurrent `load` calls share one read.
- Show snack bars through `showWarning`, which keeps one at a time; `withdrawWarning` relies on that.
- The search box stays mounted during a refresh, so `_FollowChanges` updates its text and suggestions.
- The card's description excludes the favourite button, which names its car park. In the reorderable list (`inReorderableList`) the description must not be its own semantics node, or it loses the move actions.

## Testing

- All tests are in `test/widget_test.dart`, using `MockClient`, fake location services and in-memory preferences (set in `setUp`).
- A pending location shows a spinner, so `pumpAndSettle` times out. Pump fixed frames instead (`_pumpFrames`, or `settle: false`).
- The list builds only what is near the viewport; enlarge `tester.view` when a test needs several cards.

## Notes

- Dart SDK constraint is `^3.13.0`, and the code uses recent syntax (records, patterns, null-aware elements such as `?suburb`). Keep that in mind before assuming older Dart/Flutter versions.
- The project targets Android and iOS only (web/windows/macos/linux folders were removed). The Android app id and iOS bundle id are both `com.parkandridemate.parkandridemateapplication`, from the domain parkandridemate.com (no `_` or `-`, which only one platform each allows). It cannot change once published. The name people see is Park&Ride Mate everywhere (`appName`, the Android label and iOS display name written with `&amp;`, the README heading, the feedback subject, and the map User-Agent as the token `userAgentName` made from `appName`). The feedback address is `feedback@parkandridemate.com`. A test keeps the visible names in step and checks the old name "Peak to Park" is gone.
- Location permissions are declared in `android/app/src/main/AndroidManifest.xml` and `ios/Runner/Info.plist`.
