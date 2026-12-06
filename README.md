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
  bar and the time of the reading.
- **Car park details:** tap a card for its name, suburb and address, a map,
  total and free spaces, when it was last updated, your straight-line distance,
  and, for each day of the week, a bar graph of how full it was at each hour
  (from the latest reading of that weekday, within the past 7 days). The map is OpenStreetMap, which is sent the
  car park's position, not yours. Busy times come from the Car Park API's
  history, one request per day, and are not shown if it cannot be loaded.
  "Open in Maps" asks whether to open the car park in Google Maps or Waze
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
- **Settings:** about the app, its version and a link to email feedback to
  `feedback@parkandridemate.com`. Without an email
  app, the address is copied instead.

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
- An API key from the
  [TfNSW Open Data Hub](https://opendata.transport.nsw.gov.au/) with access to
  the Car Park API

## Getting started

1. Copy the example environment file. The app will not build without `.env`.

   ```sh
   cp .env.example .env
   ```

2. Add your key to `.env`:

   ```
   PARK_N_RIDE_API_KEY=your_key_here
   ```

3. Install dependencies and run:

   ```sh
   flutter pub get
   flutter run            # add -d <device-id> to pick a device
   ```

Alternatively, pass the key with
`--dart-define=PARK_N_RIDE_API_KEY=your_key_here`, which takes precedence over
`.env`. The `.env` file must still exist.

> **Keep your key private.** `.env` is ignored by Git, but it is bundled into
> the app, so anyone with a build can extract the key.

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

- The busy times use the Car Park API's history endpoint
  (`/v1/carpark/history`), whose request and reply have not been checked against
  a live key. If it differs, the graphs show "not available" until
  `CarParkApi.fetchHistory` and `parseHistory` are adjusted.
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
