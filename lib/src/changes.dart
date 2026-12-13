import 'dart:async';

import 'http_client.dart';

/// One change made through the gateway.
///
/// The change feed shows only changes made through the gateway, not changes made
/// directly in the database.
class Change {
  const Change({required this.seq, required this.at, required this.event});

  /// Position in the feed. Pass the last one you handled as `since` to resume.
  final int seq;

  /// When it happened (ISO text), as the gateway reports it.
  final String at;

  /// The rest of the event: what kind of change, and which connection and collection.
  final Map<String, Object?> event;
}

const _maxSeq = 9007199254740991; // the largest value the gateway accepts

/// Follows the change feed by polling `/v1/changes` and resuming from the last
/// position. Only events this token may see are returned.
///
/// With no [since], the stream starts from now (it skips what already happened).
/// If events were removed between [since] and the oldest one kept, [onGap] is
/// called once per gap so you can re-read your data in full.
/// An API error ends the stream with that error; start a new stream from the last
/// `seq` you handled to continue.
Stream<Change> followChanges(
  ApiHttp http, {
  int? since,
  Duration pollInterval = const Duration(seconds: 2),
  int limit = 100,
  void Function()? onGap,
}) {
  var cancelled = false;
  late final StreamController<Change> controller;

  Future<void> run() async {
    var position = since;
    // "From now": ask for the newest position without reading any events.
    if (position == null) {
      final first = await http.request(
        'GET',
        '/v1/changes',
        query: {'since': '$_maxSeq', 'limit': '1'},
      );
      position = _int(first is Map<String, Object?> ? first['head'] : null);
    }
    while (!cancelled) {
      final body = await http.request(
        'GET',
        '/v1/changes',
        query: {'since': '$position', 'limit': '$limit'},
      );
      final map =
          body is Map<String, Object?> ? body : const <String, Object?>{};
      if (map['gap'] == true) onGap?.call();
      final data = map['data'];
      if (data is List) {
        for (final item in data.whereType<Map<String, Object?>>()) {
          if (cancelled) return;
          final event = Map<String, Object?>.of(item)
            ..remove('seq')
            ..remove('at');
          controller.add(
            Change(
              seq: _int(item['seq']),
              at: item['at']?.toString() ?? '',
              event: event,
            ),
          );
        }
      }
      final next = _int(map['next'], fallback: position!);
      final more = data is List && data.length >= limit;
      position = next;
      // A full page means there may be more waiting: read on without pausing.
      if (!more && !cancelled) await http.pause(pollInterval);
    }
  }

  controller = StreamController<Change>(
    onListen: () {
      run().then((_) {
        if (!controller.isClosed) controller.close();
      }, onError: (Object error, StackTrace stack) {
        if (!controller.isClosed) {
          controller.addError(error, stack);
          controller.close();
        }
      });
    },
    onCancel: () => cancelled = true,
  );
  return controller.stream;
}

int _int(Object? value, {int fallback = 0}) =>
    value is num ? value.toInt() : fallback;
