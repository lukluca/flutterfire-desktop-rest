import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_firestore_desktop_rest/cloud_firestore_desktop_rest.dart';
import 'package:cloud_firestore_desktop_rest/src/missing_source_warning.dart';
import 'package:cloud_firestore_desktop_rest/src/withheld_token_warning.dart';
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart'
    show FirebaseFirestorePlatform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_desktop_rest/firebase_core_desktop_rest.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    show FirebasePlatform;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _documents = 'projects/demo-project/databases/(default)/documents';
var _appCount = 0;

void main() {
  late List<http.Request> requests;
  late Future<http.Response> Function(http.Request) answer;
  late FirebaseFirestore firestore;

  http.Response json(Object? body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );

  http.Response found(Map<String, Object?>? fields) => json([
    {
      'found': {'name': '$_documents/users/ada', 'fields': ?fields},
      'readTime': '2026-01-31T10:20:30.123456Z',
    },
  ]);

  final written = {'writeResults': <Object?>[], 'commitTime': 'now'};

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    // Each group about a warning sets its own back.
    warnedOfMissingSource = true;
    warnedOfWithheldToken = true;
    requests = [];
    answer = (_) async => json(written);
    FirebaseCoreRest.registerWith();
    Firebase.delegatePackingProperty = FirebasePlatform.instance;
    // `FieldValue` keeps the first factory it finds.
    CloudFirestoreRest.registerWith();
    FirebaseFirestorePlatform.instance = CloudFirestoreRest(
      client: MockClient((request) {
        requests.add(request);
        return answer(request);
      }),
    );
    // `FirebaseFirestore` caches its instances by app name.
    final app = await Firebase.initializeApp(
      name: 'app-${_appCount++}',
      options: const FirebaseOptions(
        apiKey: 'key',
        appId: 'app',
        messagingSenderId: '0',
        projectId: 'demo-project',
      ),
    );
    firestore = FirebaseFirestore.instanceFor(app: app);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    CloudFirestoreRest.idTokenSource = null;
  });

  Map<String, Object?> sent() =>
      jsonDecode(requests.single.body) as Map<String, Object?>;

  Map<String, Object?> sentWrite() =>
      (sent()['writes']! as List<Object?>).single! as Map<String, Object?>;

  Matcher failsWith(String code, [Object? message]) => throwsA(
    isA<FirebaseException>()
        .having((e) => e.plugin, 'plugin', 'cloud_firestore')
        .having((e) => e.code, 'code', code)
        .having((e) => e.message, 'message', message ?? isNotEmpty),
  );

  test('registerWith installs the implementation', () {
    CloudFirestoreRest.registerWith();

    expect(FirebaseFirestorePlatform.instance, isA<CloudFirestoreRest>());
  });

  test('requests use the HttpOverrides set after registerWith, and share one '
      'client', () async {
    final previous = HttpOverrides.current;
    addTearDown(() => HttpOverrides.global = previous);
    // Lets the server and the client below be real ones.
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      request.response.write('{}');
      await request.response.close();
    });

    // The order of an app: the plugin registrant, then `main()`.
    CloudFirestoreRest.registerWith();
    final overrides = _CountingHttpOverrides();
    HttpOverrides.global = overrides;

    for (final databaseId in ['one', 'two']) {
      final database = FirebaseFirestore.instanceFor(
        app: firestore.app,
        databaseId: databaseId,
      )..useFirestoreEmulator('127.0.0.1', server.port);
      await database.doc('users/ada').delete();
    }

    expect(overrides.clients, hasLength(1));
  });

  group('a reference', () {
    test('knows its place', () {
      final document = firestore.collection('users').doc('ada');
      final messages = document.collection('messages');

      expect((document.id, document.path), ('ada', 'users/ada'));
      expect(document.parent.path, 'users');
      expect(document.parent.parent, isNull);
      expect((messages.id, messages.path), ('messages', 'users/ada/messages'));
      expect(messages.parent, document);
      expect(messages.doc('1').path, 'users/ada/messages/1');
    });

    test('without a path has a new random ID', () {
      final ids = {
        for (var i = 0; i < 100; i++) firestore.collection('users').doc().id,
      };

      expect(ids, hasLength(100));
      expect(ids, everyElement(matches(RegExp(r'^[a-zA-Z0-9]{20}$'))));
    });
  });

  group('get', () {
    test('asks for the document of the project and database', () async {
      answer = (_) async => found({});

      await firestore.doc('users/ada').get();

      final request = requests.single;
      expect(request.method, 'POST');
      expect(
        '${request.url}',
        'https://firestore.googleapis.com/v1/projects/demo-project/databases/'
            '(default)/documents:batchGet',
      );
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(request.followRedirects, isFalse);
      expect(sent(), {
        'documents': ['$_documents/users/ada'],
      });
    });

    test('asks another database when the app names one', () async {
      answer = (_) async => found({});

      await FirebaseFirestore.instanceFor(
        app: firestore.app,
        databaseId: 'other',
      ).doc('users/ada').get();

      expect(
        requests.single.url.path,
        '/v1/projects/demo-project/databases/other/documents:batchGet',
      );
      expect(sent(), {
        'documents': [
          'projects/demo-project/databases/other/documents/users/ada',
        ],
      });
    });

    test('returns the data', () async {
      answer = (_) async => found({
        'name': {'stringValue': 'è'},
        'address': {
          'mapValue': {
            'fields': {
              'city': {'stringValue': 'Turin'},
            },
          },
        },
      });

      final snapshot = await firestore.doc('users/ada').get();

      expect(snapshot.exists, isTrue);
      expect(snapshot.id, 'ada');
      expect(snapshot.reference, firestore.doc('users/ada'));
      expect(snapshot.data(), {
        'name': 'è',
        'address': {'city': 'Turin'},
      });
      expect(snapshot.get('address.city'), 'Turin');
      expect(() => snapshot.get('missing'), throwsStateError);
      expect(snapshot.metadata.isFromCache, isFalse);
      expect(snapshot.metadata.hasPendingWrites, isFalse);
    });

    test('of a document without fields returns empty data', () async {
      answer = (_) async => found(null);

      final snapshot = await firestore.doc('users/ada').get();

      expect(snapshot.exists, isTrue);
      expect(snapshot.data(), isEmpty);
    });

    test('of a document that does not exist is not an error', () async {
      answer = (_) async => json([
        {'missing': '$_documents/users/ada', 'readTime': 'now'},
      ]);

      final snapshot = await firestore.doc('users/ada').get();

      expect(snapshot.exists, isFalse);
      expect(snapshot.data(), isNull);
    });

    test('from the cache is not implemented', () async {
      await expectLater(
        firestore.doc('users/ada').get(const GetOptions(source: Source.cache)),
        throwsUnimplementedError,
      );
      expect(requests, isEmpty);
    });
  });

  test('set replaces the document', () async {
    await firestore.doc('users/ada').set({'name': 'Ada'});

    expect(requests.single.url.path, endsWith('/documents:commit'));
    expect(sentWrite(), {
      'update': {
        'name': '$_documents/users/ada',
        'fields': {
          'name': {'stringValue': 'Ada'},
        },
      },
    });
  });

  test('add creates a document with a new ID', () async {
    final document = await firestore.collection('users').add({'name': 'Ada'});

    expect(
      (sentWrite()['update']! as Map<String, Object?>)['name'],
      '$_documents/users/${document.id}',
    );
  });

  test('delete deletes the document', () async {
    await firestore.doc('users/ada').delete();

    expect(requests.single.url.path, endsWith('/documents:commit'));
    expect(sentWrite(), {'delete': '$_documents/users/ada'});
  });

  group('a server timestamp', () {
    test('is a transform, not a field', () async {
      await firestore.doc('users/ada').set({
        'name': 'Ada',
        'at': FieldValue.serverTimestamp(),
        'login': {'last': FieldValue.serverTimestamp()},
        r'a.b`\': FieldValue.serverTimestamp(),
      });

      Map<String, Object?> transform(String path) => {
        'fieldPath': path,
        'setToServerValue': 'REQUEST_TIME',
      };
      expect(sentWrite(), {
        'update': {
          'name': '$_documents/users/ada',
          'fields': {
            'name': {'stringValue': 'Ada'},
            'login': {
              'mapValue': {'fields': <String, Object?>{}},
            },
          },
        },
        'updateTransforms': [
          transform('at'),
          transform('login.last'),
          transform(r'`a.b\`\\`'),
        ],
      });
    });

    test('inside a list is refused', () async {
      for (final item in [
        FieldValue.serverTimestamp(),
        {'at': FieldValue.serverTimestamp()},
      ]) {
        await expectLater(
          firestore.doc('users/ada').set({
            'list': [item],
          }),
          throwsArgumentError,
        );
      }
      expect(requests, isEmpty);
    });
  });

  group('values', () {
    final values = <String, (Object?, Map<String, Object?>)>{
      'a string': ('è', {'stringValue': 'è'}),
      'a bool': (true, {'booleanValue': true}),
      'an integer': (3, {'integerValue': '3'}),
      'the largest integer': (
        9223372036854775807,
        {'integerValue': '9223372036854775807'},
      ),
      'a double': (2.5, {'doubleValue': 2.5}),
      'an infinity': (double.negativeInfinity, {'doubleValue': '-Infinity'}),
      'null': (null, {'nullValue': null}),
      'a list': (
        [1, 'a', null],
        {
          'arrayValue': {
            'values': [
              {'integerValue': '1'},
              {'stringValue': 'a'},
              {'nullValue': null},
            ],
          },
        },
      ),
      'a map': (
        {
          'b': {'c': false},
        },
        {
          'mapValue': {
            'fields': {
              'b': {
                'mapValue': {
                  'fields': {
                    'c': {'booleanValue': false},
                  },
                },
              },
            },
          },
        },
      ),
      'a timestamp': (
        Timestamp(1769854830, 1002003),
        {'timestampValue': '2026-01-31T10:20:30.001002003Z'},
      ),
      'the first timestamp': (
        Timestamp(-62135596800, 0),
        {'timestampValue': '0001-01-01T00:00:00.000000000Z'},
      ),
      'a timestamp before 1970': (
        Timestamp(-1, 500000000),
        {'timestampValue': '1969-12-31T23:59:59.500000000Z'},
      ),
    };
    for (final MapEntry(key: name, value: (value, encoded)) in values.entries) {
      test('$name goes both ways', () async {
        await firestore.doc('users/ada').set({'value': value});
        expect((sentWrite()['update']! as Map<String, Object?>)['fields'], {
          'value': encoded,
        });

        answer = (_) async => found({'value': encoded});
        final snapshot = await firestore.doc('users/ada').get();
        expect(snapshot['value'], value);
        expect(snapshot['value'] is double, value is double);
      });
    }

    test('NaN goes both ways', () async {
      await firestore.doc('users/ada').set({'value': double.nan});
      expect(requests.single.body, contains('{"doubleValue":"NaN"}'));

      answer = (_) async => found({
        'value': {'doubleValue': 'NaN'},
      });
      expect((await firestore.doc('users/ada').get())['value'], isNaN);
    });

    test('a DateTime is sent as a timestamp', () async {
      await firestore.doc('users/ada').set({
        'value': DateTime.utc(2026, 1, 31, 10, 20, 30, 1, 2),
      });

      expect(requests.single.body, contains('2026-01-31T10:20:30.001002000Z'));
    });

    for (final (encoded, value) in [
      ({'doubleValue': 3}, 3.0),
      ({'arrayValue': <String, Object?>{}}, <Object?>[]),
      ({'mapValue': <String, Object?>{}}, <String, Object?>{}),
      ({'timestampValue': '1970-01-01T00:00:01Z'}, Timestamp(1, 0)),
      ({'timestampValue': '1970-01-01T00:00:01.5Z'}, Timestamp(1, 500000000)),
    ]) {
      test('$encoded is read', () async {
        answer = (_) async => found({'value': encoded});

        final read = (await firestore.doc('users/ada').get())['value'];

        expect(read, value);
        expect(read is double, value is double);
      });
    }

    for (final value in [
      const GeoPoint(1, 2),
      Blob(Uint8List(1)),
      const VectorValue([1]),
    ]) {
      test('a ${value.runtimeType} is not implemented', () async {
        await expectLater(
          firestore.doc('users/ada').set({
            'a': {'b': value},
          }),
          throwsA(
            isA<UnimplementedError>().having(
              (e) => e.message,
              'message',
              contains('a.b'),
            ),
          ),
        );
        expect(requests, isEmpty);
      });
    }

    test('a reference is not implemented', () async {
      await expectLater(
        firestore.doc('users/ada').set({'a': firestore.doc('users/bob')}),
        throwsUnimplementedError,
      );
    });

    test('of a type Firestore does not have are refused', () async {
      await expectLater(
        firestore.doc('users/ada').set({'a': BigInt.one}),
        throwsA(isA<ArgumentError>().having((e) => e.name, 'name', 'a')),
      );
      expect(requests, isEmpty);
    });

    for (final encoded in [
      {
        'geoPointValue': {'latitude': 1, 'longitude': 2},
      },
      {'bytesValue': 'AA=='},
      {'referenceValue': '$_documents/users/bob'},
      {
        'mapValue': {
          'fields': {
            '__type__': {'stringValue': '__vector__'},
            'value': {'arrayValue': <String, Object?>{}},
          },
        },
      },
    ]) {
      test('${encoded.keys.single} cannot be read', () async {
        answer = (_) async => found({'place': encoded});

        await expectLater(
          firestore.doc('users/ada').get(),
          throwsA(
            isA<UnimplementedError>().having(
              (e) => e.message,
              'message',
              contains('place'),
            ),
          ),
        );
      });
    }
  });

  group('settings', () {
    test('say that there is no offline cache', () {
      expect(firestore.settings.persistenceEnabled, isFalse);

      firestore.settings = const Settings(host: 'example.com');

      expect(firestore.settings.persistenceEnabled, isFalse);
    });

    test('that enable the offline cache are refused', () {
      expect(
        () => firestore.settings = const Settings(persistenceEnabled: true),
        throwsUnimplementedError,
      );
      expect(firestore.settings.persistenceEnabled, isFalse);
    });

    for (final (name, change, origin) in [
      (
        'the host',
        (FirebaseFirestore it) =>
            it.settings = const Settings(host: 'example.com'),
        'https://example.com',
      ),
      (
        'an emulator',
        (FirebaseFirestore it) => it.useFirestoreEmulator('localhost', 8080),
        'http://localhost:8080',
      ),
      (
        'an emulator with an IPv6 address',
        (FirebaseFirestore it) => it.useFirestoreEmulator('[::1]', 8080),
        'http://[::1]:8080',
      ),
    ]) {
      test('change the address: $name', () async {
        change(firestore);

        await firestore.doc('users/ada').delete();

        expect(requests.single.url.origin, origin);
      });
    }

    test('useEmulator of the interface changes the address', () async {
      final platform = FirebaseFirestorePlatform.instanceFor(
        app: firestore.app,
        databaseId: '(default)',
      )..useEmulator('localhost', 8080);

      await platform.doc('users/ada').delete();

      expect(requests.single.url.origin, 'http://localhost:8080');
    });
  });

  group('the ID token', () {
    late List<String> askedFor;

    setUp(() {
      askedFor = [];
      CloudFirestoreRest.idTokenSource = (app) async {
        askedFor.add(app.name);
        return 'token-${askedFor.length}';
      };
    });

    test('of the same app goes with each request, always read again', () async {
      await firestore.doc('users/ada').set({});
      await firestore.doc('users/ada').delete();

      expect(
        [for (final request in requests) request.headers['Authorization']],
        ['Bearer token-1', 'Bearer token-2'],
      );
      expect(askedFor, [firestore.app.name, firestore.app.name]);
    });

    test('is left out when nobody is signed in', () async {
      CloudFirestoreRest.idTokenSource = (_) async => null;

      await firestore.doc('users/ada').delete();

      expect(requests.single.headers, isNot(contains('Authorization')));
    });

    test('is left out when no source is set', () async {
      CloudFirestoreRest.idTokenSource = null;

      await firestore.doc('users/ada').delete();

      expect(requests.single.headers, isNot(contains('Authorization')));
    });

    test('is sent to an emulator on this machine', () async {
      firestore.useFirestoreEmulator('127.0.0.1', 8080);

      await firestore.doc('users/ada').delete();

      expect(requests.single.headers['Authorization'], 'Bearer token-1');
    });

    test('is not sent in the clear to another machine', () async {
      firestore.useFirestoreEmulator('192.168.1.10', 8080);

      await firestore.doc('users/ada').delete();

      expect(requests.single.headers, isNot(contains('Authorization')));
      expect(askedFor, isEmpty);
    });

    for (final (exception, code) in [
      (
        FirebaseException(plugin: 'auth', code: 'network-request-failed'),
        'unavailable',
      ),
      (
        FirebaseException(plugin: 'auth', code: 'user-token-expired'),
        'unauthenticated',
      ),
      (http.ClientException('refused'), 'unavailable'),
      (const SocketException('refused'), 'unavailable'),
      (TimeoutException('too slow'), 'unavailable'),
      (const FormatException('bad'), 'unauthenticated'),
    ]) {
      test('whose source throws $exception is $code, and nothing is '
          'sent', () async {
        CloudFirestoreRest.idTokenSource = (_) async => throw exception;

        await expectLater(firestore.doc('users/ada').delete(), failsWith(code));
        expect(requests, isEmpty);
      });
    }

    test('whose source throws an Error fails with that same Error', () async {
      final bug = StateError('bug');
      CloudFirestoreRest.idTokenSource = (_) async => throw bug;

      await expectLater(
        firestore.doc('users/ada').delete(),
        throwsA(same(bug)),
      );
    });
  });

  group('the warning', () {
    late List<String?> printed;

    setUp(() {
      warnedOfMissingSource = false;
      warnedOfWithheldToken = false;
      printed = [];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add(message);
      addTearDown(() => debugPrint = original);
    });

    test('about a missing source is printed once', () async {
      await firestore.doc('users/ada').delete();
      await firestore.doc('users/ada').delete();

      expect(printed.single, contains('CloudFirestoreRest.idTokenSource'));
      expect(requests, hasLength(2));
    });

    test('about a withheld token is printed once', () async {
      CloudFirestoreRest.idTokenSource = (_) async => 'id-token';
      firestore.useFirestoreEmulator('192.168.1.10', 8080);

      await firestore.doc('users/ada').delete();
      await firestore.doc('users/ada').delete();

      expect(printed.single, contains('192.168.1.10'));
      expect(requests, hasLength(2));
    });

    test('is not printed when the token is sent', () async {
      CloudFirestoreRest.idTokenSource = (_) async => 'id-token';

      await firestore.doc('users/ada').delete();

      expect(printed, isEmpty);
    });
  });

  group('an error', () {
    const statuses = {
      'PERMISSION_DENIED': (403, 'permission-denied'),
      'INVALID_ARGUMENT': (400, 'invalid-argument'),
      'NOT_FOUND': (404, 'not-found'),
      'UNAUTHENTICATED': (401, 'unauthenticated'),
      'UNAVAILABLE': (503, 'unavailable'),
      'DEADLINE_EXCEEDED': (504, 'deadline-exceeded'),
      'RESOURCE_EXHAUSTED': (429, 'resource-exhausted'),
      'NEW_STATUS': (500, 'unknown'),
    };
    for (final MapEntry(key: status, value: (http, code)) in statuses.entries) {
      test('$status is $code', () async {
        final error = {
          'error': {'code': http, 'message': 'Why.', 'status': status},
        };

        answer = (_) async => json(error, http);
        await expectLater(
          firestore.doc('users/ada').set({}),
          failsWith(code, 'Why.'),
        );

        // As `batchGet` sends it.
        answer = (_) async => json([error], http);
        await expectLater(
          firestore.doc('users/ada').get(),
          failsWith(code, 'Why.'),
        );
      });
    }

    for (final (status, code) in [
      (302, 'unknown'),
      (403, 'permission-denied'),
      (503, 'unavailable'),
    ]) {
      test('$status with a page that is not JSON is $code', () async {
        answer = (_) async => http.Response('<html></html>', status);

        await expectLater(firestore.doc('users/ada').get(), failsWith(code));
      });
    }

    test('is internal when the answer cannot be read', () async {
      answer = (_) async => http.Response('<html></html>', 200);
      await expectLater(
        firestore.doc('users/ada').set({}),
        failsWith('internal'),
      );
      await expectLater(
        firestore.doc('users/ada').get(),
        failsWith('internal'),
      );

      answer = (_) async => found({
        'a': {'integerValue': 'x'},
      });
      await expectLater(
        firestore.doc('users/ada').get(),
        failsWith('internal'),
      );
    });

    test('is unavailable when the server cannot be reached', () async {
      answer = (_) async => throw http.ClientException('refused');

      await expectLater(
        firestore.doc('users/ada').get(),
        failsWith('unavailable'),
      );
    });
  });

  group('a request over its timeout', () {
    testWidgets('is deadline-exceeded', (tester) async {
      answer = (_) => Completer<http.Response>().future;

      final result = expectLater(
        firestore.doc('users/ada').get(),
        failsWith('deadline-exceeded'),
      );
      await tester.pump(const Duration(seconds: 31));
      await result;
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('while the ID token is read writes nothing afterwards', (
      tester,
    ) async {
      final token = Completer<String?>();
      CloudFirestoreRest.idTokenSource = (_) => token.future;

      final result = expectLater(
        firestore.doc('users/ada').set({}),
        failsWith('deadline-exceeded'),
      );
      await tester.pump(const Duration(seconds: 31));
      await result;
      token.complete('id-token');
      await tester.pump();

      expect(requests, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('not implemented:', () {
    final calls = <String, FutureOr<Object?> Function()>{
      'update': () => firestore.doc('users/ada').update({'a': 1}),
      'set with merge': () =>
          firestore.doc('users/ada').set({}, SetOptions(merge: true)),
      'set with mergeFields': () =>
          firestore.doc('users/ada').set({}, SetOptions(mergeFields: ['a'])),
      'snapshots of a document': () => firestore.doc('users/ada').snapshots(),
      'snapshots of a collection': () =>
          firestore.collection('users').snapshots(),
      'get of a collection': () => firestore.collection('users').get(),
      'where': () => firestore.collection('users').where('a', isEqualTo: 1),
      'where with a filter': () =>
          firestore.collection('users').where(Filter('a', isEqualTo: 1)),
      'orderBy': () => firestore.collection('users').orderBy('a'),
      'limit': () => firestore.collection('users').limit(1),
      'count': () => firestore.collection('users').count(),
      'collectionGroup': () => firestore.collectionGroup('users'),
      'batch': () => firestore.batch(),
      'runTransaction': () => firestore.runTransaction((_) async => null),
      'enableNetwork': () => firestore.enableNetwork(),
      'disableNetwork': () => firestore.disableNetwork(),
      'clearPersistence': () => firestore.clearPersistence(),
      'waitForPendingWrites': () => firestore.waitForPendingWrites(),
      'terminate': () => firestore.terminate(),
      'FieldValue.delete': FieldValue.delete,
      'FieldValue.increment': () => FieldValue.increment(1),
      'FieldValue.arrayUnion': () => FieldValue.arrayUnion([1]),
      'FieldValue.arrayRemove': () => FieldValue.arrayRemove([1]),
    };
    for (final MapEntry(key: name, value: call) in calls.entries) {
      test(name, () async {
        await expectLater(() async => await call(), throwsUnimplementedError);
        expect(requests, isEmpty);
      });
    }
  });
}

class _CountingHttpOverrides extends HttpOverrides {
  final clients = <HttpClient>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    clients.add(client);
    return client;
  }
}
