import 'dart:async';
import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

import '../models/busy_times.dart';
import '../models/car_park.dart';
import '../nsw_time.dart';

class CarParkApiException implements Exception {
  CarParkApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Client for the TfNSW Car Park API.
///
/// The key is read from `PARK_N_RIDE_API_KEY` in the project's `.env` file
/// (bundled as an asset and loaded in `main`), falling back to
/// `--dart-define=PARK_N_RIDE_API_KEY=...`.
class CarParkApi {
  CarParkApi({http.Client? client, String? apiKey})
    : _client = client ?? http.Client(),
      _apiKey = apiKey ?? _keyFromEnv();

  static String _keyFromEnv() {
    const defined = String.fromEnvironment('PARK_N_RIDE_API_KEY');
    if (defined.isNotEmpty) return defined;
    return dotenv.isInitialized
        ? (dotenv.maybeGet('PARK_N_RIDE_API_KEY') ?? '').trim()
        : '';
  }

  static const _fullListUrl =
      'https://api.transport.nsw.gov.au/v1/carpark/full-list';

  static const _historyHost = 'api.transport.nsw.gov.au';
  static const _historyPath = '/v1/carpark/history';

  /// How long to wait for a reply.
  static const _timeLimit = Duration(seconds: 20);

  /// How long to wait for each day of history, of which there are several.
  static const _historyTimeLimit = Duration(seconds: 10);

  /// How long to go on asking for more days of history. What has come by then
  /// is used.
  static const _historyBudget = Duration(seconds: 20);

  final http.Client _client;
  final String _apiKey;

  bool get hasApiKey => _apiKey.isNotEmpty;

  /// Fetches every facility with its current occupancy in a single request.
  Future<List<CarPark>> fetchAll() async {
    if (!hasApiKey) {
      throw CarParkApiException(
        'No API key. Add PARK_N_RIDE_API_KEY=<your key> to the .env file.',
      );
    }

    final http.Response response;
    try {
      response = await _client
          .get(
            Uri.parse(_fullListUrl),
            headers: {
              'Authorization': 'apikey $_apiKey',
              'Accept': 'application/json',
            },
          )
          .timeout(_timeLimit);
    } on TimeoutException {
      throw CarParkApiException(
        'The car park data took too long to load. Please try again.',
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw CarParkApiException(
        'The API key was rejected (${response.statusCode}).',
      );
    }
    if (response.statusCode != 200) {
      throw CarParkApiException(
        'Car Park API returned ${response.statusCode}.',
      );
    }

    final list = jsonDecode(response.body) as List<dynamic>;
    final carParks = [
      for (final item in list) CarPark.fromJson(item as Map<String, dynamic>),
    ].where((c) => c.spots > 0).toList();
    if (carParks.isEmpty) {
      throw CarParkApiException('No car park data was returned.');
    }
    return carParks;
  }

  /// The readings kept for one car park on [day].
  ///
  /// NOTE: the request and reply formats of the history endpoint have not been
  /// checked against a live key. [parseHistory] accepts several shapes.
  Future<List<OccupancyReading>> fetchHistory(
    String facilityId,
    DateTime day,
  ) async {
    if (!hasApiKey) {
      throw CarParkApiException(
        'No API key. Add PARK_N_RIDE_API_KEY=<your key> to the .env file.',
      );
    }
    final month = day.month.toString().padLeft(2, '0');
    final date = '${day.year}-$month-${day.day.toString().padLeft(2, '0')}';
    final http.Response response;
    try {
      response = await _client
          .get(
            Uri.https(_historyHost, _historyPath, {
              'facility': facilityId,
              'eventdate': date,
            }),
            headers: {
              'Authorization': 'apikey $_apiKey',
              'Accept': 'application/json',
            },
          )
          .timeout(_historyTimeLimit);
    } on TimeoutException {
      throw CarParkApiException('The history took too long to load.');
    } on Exception {
      // No signal, a dropped connection and the like.
      throw CarParkApiException('The history could not be loaded.');
    }
    if (response.statusCode != 200) {
      throw CarParkApiException(
        'Car Park history returned ${response.statusCode}.',
      );
    }
    try {
      return parseHistory(response.body);
    } on FormatException {
      throw CarParkApiException('The car park history was not readable.');
    }
  }

  /// The readings for each of the last [days] days before [today], one request
  /// at a time to stay within the API's rate limit. If the first request fails
  /// the history is taken to be unavailable; a later day that fails is skipped.
  /// After [budget] no more days are asked for. Stops with an exception once
  /// [isCancelled] says the answer is not wanted. [onIncomplete] is called if
  /// some days are missing. [today] is the date in New South Wales, where the
  /// readings are from.
  Future<List<OccupancyReading>> fetchRecentHistory(
    String facilityId, {
    int days = 7,
    DateTime? today,
    bool Function()? isCancelled,
    Duration budget = _historyBudget,
    void Function()? onIncomplete,
  }) async {
    final start = today ?? nswTime();
    final clock = Stopwatch()..start();
    final readings = <OccupancyReading>[];
    for (var back = 1; back <= days; back++) {
      if (isCancelled?.call() ?? false) {
        throw CarParkApiException('The history is no longer needed.');
      }
      if (back > 1 && clock.elapsed >= budget) {
        onIncomplete?.call();
        break;
      }
      final day = DateTime(start.year, start.month, start.day - back);
      try {
        readings.addAll(await fetchHistory(facilityId, day));
      } on CarParkApiException {
        if (back == 1) rethrow;
        onIncomplete?.call();
      }
    }
    if (readings.isEmpty) {
      throw CarParkApiException('No history was returned for this car park.');
    }
    return readings;
  }

  /// Reads a list of readings, or an object holding one, in which each entry
  /// has a time (`MessageDate`) and the vehicles parked (`occupancy.total`).
  /// Entries that cannot be read are skipped.
  static List<OccupancyReading> parseHistory(String body) {
    final decoded = jsonDecode(body);
    final List<dynamic> entries = switch (decoded) {
      final List<dynamic> list => list,
      // One reading on its own.
      final Map<String, dynamic> map when map.containsKey('occupancy') => [map],
      final Map<String, dynamic> map => [
        for (final value in map.values)
          if (value is List<dynamic>) ...value,
      ],
      _ => throw const FormatException('Unexpected history'),
    };
    final readings = <OccupancyReading>[];
    for (final entry in entries) {
      if (entry is! Map<String, dynamic>) continue;
      final rawTime =
          entry['MessageDate'] ?? entry['messageDate'] ?? entry['time'];
      // The time at the car park, as given: a zone, if there is one, is dropped.
      final time = DateTime.tryParse(
        '$rawTime'.trim().replaceFirst(
          // After a time, so that the day in a date is not taken for a zone.
          RegExp(
            r'(?<=:\d\d(?:\.\d+)?)\s*(?:Z|[+-]\d\d(?::?\d\d)?)$',
            caseSensitive: false,
          ),
          '',
        ),
      );
      if (time == null) continue;
      final occupancy = entry['occupancy'];
      final total = occupancy is Map<String, dynamic>
          ? occupancy['total']
          : occupancy;
      final occupied = int.tryParse('$total');
      if (occupied == null) continue;
      readings.add(OccupancyReading(time: time, occupied: occupied));
    }
    return readings;
  }
}
