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
    _checkStatus(response.statusCode, 'Car Park API');

    final List<CarPark> carParks;
    try {
      final list = jsonDecode(response.body) as List<dynamic>;
      carParks = [
        for (final item in list) CarPark.fromJson(item as Map<String, dynamic>),
      ].where((c) => c.spots > 0).toList();
    } catch (_) {
      // Whatever is wrong with a reply that is not the list of car parks, such
      // as an error page, the screen shows this and not the raw error.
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
    _checkStatus(response.statusCode, 'Car Park history');
    try {
      return parseHistory(response.body);
    } catch (_) {
      throw CarParkApiException('The car park history was not readable.');
    }
  }

  /// Throws, in plain words, unless the reply is a 200. [what] names the
  /// request in the message for a status with nothing more to say.
  static void _checkStatus(int status, String what) {
    if (status == 200) return;
    if (status == 401 || status == 403) {
      throw CarParkApiException('The car park service refused the request ($status).');
    }
    if (status == 429) {
      throw CarParkApiException('The car park service is busy ($status). Please try again in a moment.');
    }
    if (status >= 500) {
      throw CarParkApiException('The car park service is unavailable right now ($status). Please try again soon.');
    }
    throw CarParkApiException('$what returned $status.');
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
    final fetched = await fetchHistoryDays(
      facilityId,
      pastDays(days, today),
      isCancelled: isCancelled,
      budget: budget,
      onIncomplete: onIncomplete,
    );
    final readings = [for (final day in fetched.values) ...day];
    if (readings.isEmpty) {
      throw CarParkApiException('No history was returned for this car park.');
    }
    return readings;
  }

  /// The [count] days before [today] (the date in New South Wales, by
  /// default), most recent first, as dates with no time of day.
  static List<DateTime> pastDays(int count, [DateTime? today]) {
    final start = today ?? nswTime();
    return [
      for (var back = 1; back <= count; back++) DateTime(start.year, start.month, start.day - back),
    ];
  }

  /// The readings for each of [days], in that order, one request at a time
  /// with the same rules as [fetchRecentHistory]: if the first request fails
  /// the failure is thrown, and a later day that fails is skipped. A day with
  /// no readings is in the result, with none.
  Future<Map<DateTime, List<OccupancyReading>>> fetchHistoryDays(
    String facilityId,
    List<DateTime> days, {
    bool Function()? isCancelled,
    Duration budget = _historyBudget,
    void Function()? onIncomplete,
  }) async {
    final clock = Stopwatch()..start();
    final fetched = <DateTime, List<OccupancyReading>>{};
    for (var i = 0; i < days.length; i++) {
      if (isCancelled?.call() ?? false) {
        throw CarParkApiException('The history is no longer needed.');
      }
      if (i > 0 && clock.elapsed >= budget) {
        onIncomplete?.call();
        break;
      }
      try {
        fetched[days[i]] = await fetchHistory(facilityId, days[i]);
      } on CarParkApiException {
        if (i == 0) rethrow;
        onIncomplete?.call();
      }
    }
    return fetched;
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
