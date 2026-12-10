# Park&Ride Mate

A Flutter app showing how many spaces are free at Park&Ride car parks in New
South Wales, using live data from the Transport for NSW (TfNSW) Car Park API.

> **Status:** early development.

## Features

- **Nearby car parks:** those within 20 km (straight-line) of you, nearest
  first.
- **Search:** find any suburb or car park by name, however far away, and see
  your straight-line distance to it.
- **Availability cards:** free and total spaces, a status label, an occupancy
  bar and how long ago the reading was taken.
- **Map view:** the map button beside the count of car parks swaps the cards for
  an OpenStreetMap map of every car park, marked with its free spaces, with your
  position. Tap a mark for its card, and the card for its details. The list
  button swaps back.
- **Car park details:** tap a card for its name, suburb and address, a map,
  total and free spaces, when it was last updated, your straight-line distance,
  and, for each day of the week, a bar graph of how full it was at each hour
  (from the latest reading of that weekday, within the past 7 days). The map is OpenStreetMap, which is sent the
  car park's position, not yours. Busy times come from the Car Park API's
  history, one request per day. A past day never changes, so each one is saved
  on the phone once read: the graphs then load at once, even after the app is
  closed, and later visits ask for the newest day only. They are not shown if
  nothing has been saved and the history cannot be loaded.
  "Directions" asks whether to open the car park in Google Maps or Waze
  (the app if installed, otherwise the website); only the car park's position
  is sent.
- **Refresh:** pull down on the list or tap the refresh button (the details
  page has one too, which also measures the distance again). The cards stay
  on screen while new data loads, and if it fails, with an offer to retry. A
  request gives up after 20 seconds. Data does not refresh on a timer.
- **Favourites:** tap the heart on a card to list it on the Favourites page,
  however far away it is. Touch and hold a card there to move it. Favourites
  and their order are saved on the device.
- **Navigation bar:** Home, Favourites and Settings, with the pages sliding
  across as you change. On Android, Back returns to Home before leaving the
  app.
- **Dark mode:** on the Settings page, choose Light mode, Dark mode or
  System/Auto mode, which follows the phone's setting. The choice is saved, and
  applies as soon as the app draws. Android's launch screen, a moment before
  that, follows the phone's setting.
- **Settings:** about the app, its version, a link to the privacy policy
  (`https://parkandridemate.com/privacy-policy`) and a link to email feedback to
  `feedback@parkandridemate.com`. Without a browser or an email app, the link
  or address is copied instead.

### Status colours

| Free spaces            | Colour | Label       |
| ---------------------- | ------ | ----------- |
| More than 50%          | Green  | Available   |
| 10% to 50%             | Orange | Filling Up  |
| Under 10%, at least 1  | Red    | Almost Full |
| None                   | Red    | Full        |
| Occupancy not reported | Grey   | No Data     |

Availability is an estimate and may differ from actual parking.

### Location

Location is used to list nearby car parks and measure distances. It is updated
at launch, on refresh or retry, when you pick a search and when you return to
the app. A refresh from Favourites never asks for location permission.

Search works while the location is loading or unavailable. If an update fails,
the app keeps using your last known position and says so.

## Requirements

- [Flutter](https://docs.flutter.dev/get-started/install) with Dart SDK `^3.13.0`
- An Android or iOS emulator/simulator, or a physical device
- Internet access: car park data comes from `https://api.parkandridemate.com`
  (see below). No API key is needed to build or run the app.

## Getting started

```sh
flutter pub get
flutter run            # add -d <device-id> to pick a device
```

### Where the data comes from

The app does not call Transport for NSW (TfNSW) directly. It asks
`api.parkandridemate.com`, a small Cloudflare Worker (the separate
`park-and-ride-mate-api` project) that holds the TfNSW API key, passes on only
the two requests the app uses (`/v1/carpark/full-list` and
`/v1/carpark/history`) and caches the replies for a short time. This keeps the
key out of the app, where anyone with a copy could extract it.

Emulators and simulators often default to a location outside Australia, which
leaves the nearby list empty. Set the location to somewhere in Sydney, such as
latitude `-33.87`, longitude `151.21`.

## Development

```sh
flutter analyze        # lint
flutter test           # run all tests
dart format .          # format
```

## Android release

Google Play needs the release signed with an upload key, described by
`android/key.properties` (git-ignored, never commit it):

```properties
storeFile=C:/path/to/upload-keystore.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

Create the key once with
`keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload`,
keep it outside the project, and back up the keystore and its passwords. Then
run `flutter build appbundle` and upload
`build/app/outputs/bundle/release/app-release.aab`. Without `key.properties`, or without the keystore it names,
release builds use the debug key, which Play rejects.

## Platforms

Android and iOS.

## Project layout

- `lib/main.dart` – entry point
- `lib/models/` – car park data and availability rules
- `lib/brand.dart`, `lib/theme.dart` – brand colours and the light and dark themes
- `lib/screens/` – the navigation bar, pages, search box and car park details
- `lib/widgets/` – car park cards and messages
- `lib/services/` – Car Park API client, shared data, favourites, device
  location and routing
- `test/` – widget and unit tests
- `android/`, `ios/` – platform runners

## Known limitations

- The app depends on `api.parkandridemate.com` being up. If it is not, the
  car park list cannot load, and the app says so.
- The map uses OpenStreetMap's public tile server, meant for light use. Use a
  tile provider with a key before a wide release. Its User-Agent carries the
  app name and feedback address.
- Distances are straight-line, not driving distance. Travel time is currently
  disabled.
- The car park data has no separate figure for accessible (disabled) parking.
- Search does not match the second part of a hyphenated word, such as "level"
  in "multi-level".
- A car park sharing its name with a different suburb would show both in one
  search.
- The iOS location permission message mentions distance, which appears only
  after a search.

## License

Not yet specified.
