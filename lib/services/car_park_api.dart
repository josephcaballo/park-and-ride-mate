import 'dart:async';
import 'dart:convert';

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

/// Client for the TfNSW Car Park API, reached through our own proxy.
///
/// The proxy (a Cloudflare Worker) holds the TfNSW API key and passes on only
/// the two requests used here, so the app carries no key and sends none.
class CarParkApi {
  CarParkApi({http.Client? client}) : _client = client ?? http.Client();

  static const _host = 'api.parkandridemate.com';
  static const _fullListPath = '/v1/carpark/full-list';
  static const _historyPath = '/v1/carpark/history';

  /// How long to wait for a reply.
  static const _timeLimit = Duration(seconds: 20);

  /// How long to wait for each day of history, of which there are several.
  static const _historyTimeLimit = Duration(seconds: 10);

  /// How long to go on asking for more days of history. What has come by then
  /// is used.
  static const _historyBudget = Duration(seconds: 20);

  final http.Client _client;

  /// Fetches every facility with its current occupancy in a single request.
  Future<List<CarPark>> fetchAll() async {
    final http.Response response;
    try {
      response = await _client.get(Uri.https(_host, _fullListPath), headers: {
        'Accept': 'application/json',
      }).timeout(_timeLimit);
    } on TimeoutException {
      throw CarParkApiException(
        'The car park data took too long to load. Please try again.',
      );
    } on Exception {
      // No signal, a dropped connection and the like.
      throw CarParkApiException(
        'The car park data could not be loaded. Check your connection and try again.',
      );
    }
    final status = response.statusCode;
    if (status == 401 || status == 403) {
      throw CarParkApiException('The car park service refused the request ($status).');
    }
    if (status == 429) {
      throw CarParkApiException('The car park service is busy ($status). Please try again in a moment.');
    }
    if (status >= 500) {
      throw CarParkApiException('The car park service is unavailable right now ($status). Please try again soon.');
    }
    if (status != 200) {
      throw CarParkApiException('Car Park API returned $status.');
    }

    final List<CarPark> carParks;
    try {
      // A reply that is not the list of car parks, such as an error page, is
      // not readable, and is not shown as the raw error it would give.
      final list = jsonDecode(response.body) as List<dynamic>;
      carParks = [
        for (final item in list) CarPark.fromJson(item as Map<String, dynamic>),
      ].where((c) => c.spots > 0).toList();
    } on FormatException {
      throw CarParkApiException('The car park data was not readable. Please try again.');
    } on TypeError {
      throw CarParkApiException('The car park data was not readable. Please try again.');
    }
    if (carParks.isEmpty) {
      throw CarParkApiException('No car park data was returned.');
    }
    return carParks;
  }

  /// The readings kept for one car park on [day]: a list with one reading
  /// every minute or so, each with its `MessageDate` and `occupancy`.
  /// [parseHistory] accepts other shapes as well.
  Future<List<OccupancyReading>> fetchHistory(
    String facilityId,
    DateTime day,
  ) async {
    final month = day.month.toString().padLeft(2, '0');
    final date = '${day.year}-$month-${day.day.toString().padLeft(2, '0')}';
    final http.Response response;
    try {
      response = await _client
          .get(
            Uri.https(_host, _historyPath, {
              'facility': facilityId,
              'eventdate': date,
            }),
            headers: {'Accept': 'application/json'},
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
