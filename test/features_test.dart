import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sethucms/sethucms.dart' hide contains;
import 'package:test/test.dart';

class Seen {
  Seen(this.method, this.url, this.headers, this.bodyBytes);
  final String method;
  final Uri url;
  final Map<String, String> headers;
  final List<int> bodyBytes;
  Object? get json =>
      bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(bodyBytes));
}

http.Response ok(Object? body, {int status = 200}) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

/// Answers from a queue and records what was sent.
SethuClient clientWith(List<http.Response> answers, List<Seen> seen) =>
    SethuClient(
      'https://cms.example.com',
      token: () => 'tok',
      sleep: (_) => Future<void>.delayed(const Duration(milliseconds: 1)),
      httpClient: MockClient((request) async {
        seen.add(
          Seen(request.method, request.url, request.headers, request.bodyBytes),
        );
        // Once the script runs out, a polling stream just sees nothing new.
        return answers.isEmpty
            ? ok({'data': [], 'next': 6, 'head': 6, 'gap': false})
            : answers.removeAt(0);
      }),
    );

const draftJson = {
  'id': 'd1',
  'recordId': '7',
  'values': {'status': 'paid'},
  'version': 3,
  'status': 'draft',
};

void main() {
  test('count sends the filter and cap and reads the result', () async {
    final seen = <Seen>[];
    final cms = clientWith([
      ok({
        'data': {'count': 12, 'exact': true}
      }),
      ok({
        'data': {'count': 1000, 'exact': false}
      }),
    ], seen);
    final c = cms.collection('c1', 'orders');
    final all = await c.where(eq('status', 'paid')).count(max: 50);
    final capped = await c.count();
    expect(seen[0].url.path, '/v1/connections/c1/collections/orders/count');
    expect(seen[0].url.queryParameters['max'], '50');
    expect(jsonDecode(seen[0].url.queryParameters['filter']!),
        eq('status', 'paid'));
    expect(all.count, 12);
    expect(all.exact, isTrue);
    expect(seen[1].url.queryParameters.containsKey('filter'), isFalse);
    expect(capped.exact, isFalse);
    expect(() => c.count(max: 0), throwsRangeError);
  });

  test('drafts: create, schedule, cancel, publish', () async {
    final seen = <Seen>[];
    final cms = clientWith([
      ok({'data': draftJson}, status: 201),
      ok({
        'data': {...draftJson, 'publishAt': '2027-01-01T00:00:00.000Z'}
      }),
      ok({'data': draftJson}),
      ok({
        'data': {
          'draft': {...draftJson, 'status': 'published'},
          'record': {'id': 7},
        },
      }),
    ], seen);
    final drafts = cms.collection('c1', 'orders').drafts;
    final draft = await drafts.create(recordId: 7, values: {'status': 'paid'});
    expect(seen[0].url.path, '/v1/connections/c1/collections/orders/drafts');
    expect(seen[0].json, {
      'recordId': '7',
      'values': {'status': 'paid'}
    });
    expect(seen[0].headers['Idempotency-Key'], isNotEmpty);
    expect(draft.version, 3);

    final scheduled = await drafts.schedule('d1', DateTime.utc(2027, 1, 1));
    expect(seen[1].method, 'PUT');
    expect(seen[1].url.path.endsWith('/drafts/d1/schedule'), isTrue);
    expect(seen[1].json, {'publishAt': '2027-01-01T00:00:00.000Z'});
    expect(scheduled.publishAt, '2027-01-01T00:00:00.000Z');

    await drafts.cancelSchedule('d1');
    expect(seen[2].method, 'DELETE');

    final result = await drafts.publish('d1', version: 3);
    expect(seen[3].json, {'version': 3});
    expect(result.draft.status, 'published');
    expect(result.record, {'id': 7});
  });

  test('files: upload sends raw bytes with name and access headers', () async {
    final seen = <Seen>[];
    final cms = clientWith([
      ok({
        'data': {
          'id': 'f1',
          'name': 'my photo.png',
          'contentType': 'image/png',
          'size': 3,
          'access': 'private',
          'path': '/v1/files/c1/f1',
        },
      }, status: 201),
      http.Response('', 204),
    ], seen);
    final info = await cms.files('c1').upload(
      [1, 2, 3],
      contentType: 'image/png',
      name: 'my photo.png',
      private: true,
    );
    expect(seen[0].method, 'POST');
    expect(seen[0].url.path, '/v1/connections/c1/files');
    expect(seen[0].bodyBytes, [1, 2, 3]);
    expect(seen[0].headers['content-type'], 'image/png');
    expect(seen[0].headers['X-File-Name'], 'my%20photo.png');
    expect(seen[0].headers['X-File-Access'], 'private');
    expect(info.id, 'f1');
    expect(info.private, isTrue);
    await cms.files('c1').delete('f1');
    expect(seen[1].method, 'DELETE');
  });

  test('changes: starts from now, reads events, resumes, reports gaps',
      () async {
    final seen = <Seen>[];
    final cms = clientWith([
      ok({'data': [], 'next': 5, 'head': 5, 'gap': false}),
      ok({
        'data': [
          {
            'seq': 6,
            'at': 't1',
            'type': 'record.created',
            'collection': 'orders'
          },
        ],
        'next': 6,
        'head': 6,
        'gap': false,
      }),
      ok({'data': [], 'next': 6, 'head': 6, 'gap': true}),
    ], seen);
    var gaps = 0;
    final changes = <Change>[];
    final sub = cms.changes(onGap: () => gaps++).listen(changes.add);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await sub.cancel();
    expect(changes, hasLength(1));
    expect(changes.first.seq, 6);
    expect(changes.first.event['type'], 'record.created');
    expect(changes.first.event.containsKey('seq'), isFalse);
    expect(seen[1].url.queryParameters['since'], '5');
    expect(seen[2].url.queryParameters['since'], '6');
    expect(gaps, 1);
  });

  test('changes: an API error ends the stream with that error', () async {
    final seen = <Seen>[];
    final cms = clientWith([
      ok({
        'error': {'code': 'UNAUTHORIZED', 'message': 'no'}
      }, status: 401),
    ], seen);
    expect(cms.changes(since: 0), emitsError(isA<SethuApiError>()));
  });
}
