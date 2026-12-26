import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:cloud_functions_desktop_rest/cloud_functions_desktop_rest.dart';
import 'package:cloud_functions_desktop_rest/src/missing_source_warning.dart';
import 'package:cloud_functions_desktop_rest/src/withheld_token_warning.dart';
import 'package:cloud_functions_platform_interface/cloud_functions_platform_interface.dart'
    show FirebaseFunctionsPlatform;
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_desktop_rest/firebase_core_desktop_rest.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    show FirebasePlatform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_auth.dart';

// The package does not run in a browser.
// ignore_for_file: avoid_js_rounded_ints

const _region = 'europe-west1';
var _appCount = 0;

void main() {
  late List<http.Request> requests;
  late Future<http.Response> Function(http.Request) answer;
  late FirebaseFunctions functions;
  late FakeAuthPlatform auth;

  http.Response json(Object? body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    requests = [];
    answer = (_) async => json({'result': null});
    FirebaseCoreRest.registerWith();
    Firebase.delegatePackingProperty = FirebasePlatform.instance;
    // `FirebaseFunctions` caches its instances by app name.
    final app = await Firebase.initializeApp(
      name: 'app-${_appCount++}',
      options: const FirebaseOptions(
        apiKey: 'key',
        appId: 'app',
        messagingSenderId: '0',
        projectId: 'demo-project',
      ),
    );
    FirebaseFunctionsPlatform.instance = CloudFunctionsRest(
      client: MockClient((request) {
        requests.add(request);
        return answer(request);
      }),
    );
    auth = FakeAuthPlatform.install();
    functions = FirebaseFunctions.instanceFor(app: app, region: _region);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    CloudFunctionsRest.idTokenSource = null;
  });

  Future<FirebaseFunctionsException> failureOf(Future<Object?> call) async {
    try {
      await call;
    } on FirebaseFunctionsException catch (error) {
      return error;
    }
    fail('The call did not fail.');
  }

  test('registerWith installs the implementation', () {
    CloudFunctionsRest.registerWith();

    expect(FirebaseFunctionsPlatform.instance, isA<CloudFunctionsRest>());
  });

  test('calls use the HttpOverrides set after registerWith, and share one '
      'client', () async {
    final previous = HttpOverrides.current;
    addTearDown(() => HttpOverrides.global = previous);
    // Lets the server and the client below be real ones.
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      request.response.write('{"result": "hello"}');
      await request.response.close();
    });

    // The order of an app: the plugin registrant, then `main()`.
    CloudFunctionsRest.registerWith();
    final overrides = _CountingHttpOverrides();
    HttpOverrides.global = overrides;

    for (final region in ['us-east1', 'us-west1']) {
      final regional = FirebaseFunctions.instanceFor(
        app: functions.app,
        region: region,
      )..useFunctionsEmulator('127.0.0.1', server.port);
      final result = await regional.httpsCallable('greet').call<String>();
      expect(result.data, 'hello');
    }

    expect(overrides.clients, hasLength(1));
  });

  group('the request', () {
    test('goes to the function of the project and region, with the data in '
        'the envelope', () async {
      await functions.httpsCallable('greet').call<void>({'name': 'Ada'});

      final request = requests.single;
      expect(request.method, 'POST');
      expect(
        '${request.url}',
        'https://europe-west1-demo-project.cloudfunctions.net/greet',
      );
      expect(jsonDecode(request.body), {
        'data': {'name': 'Ada'},
      });
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(request.followRedirects, isFalse);
    });

    test('without arguments sends null data', () async {
      await functions.httpsCallable('greet').call<void>();

      expect(jsonDecode(requests.single.body), {'data': null});
    });

    test('goes to the emulator when one is set', () async {
      functions.useFunctionsEmulator('localhost', 5001);

      await functions.httpsCallable('greet').call<void>();

      expect(
        '${requests.single.url}',
        'http://localhost:5001/demo-project/europe-west1/greet',
      );
    });

    test('goes to an explicit address', () async {
      await functions
          .httpsCallableFromUrl('https://greet.example.com/')
          .call<void>();

      expect('${requests.single.url}', 'https://greet.example.com/');
    });

    test('an integer JSON cannot carry travels as a typed string', () async {
      const big = 9007199254740993;
      await functions.httpsCallable('greet').call<void>({
        'list': [1, big, -big],
      });

      expect(jsonDecode(requests.single.body), {
        'data': {
          'list': [
            1,
            {
              '@type': 'type.googleapis.com/google.protobuf.Int64Value',
              'value': '$big',
            },
            {
              '@type': 'type.googleapis.com/google.protobuf.Int64Value',
              'value': '-$big',
            },
          ],
        },
      });
    });
  });

  group('the ID token', () {
    setUp(() {
      auth.signIn(() async => 'id-token');
      CloudFunctionsRest.idTokenSource = firebaseAuthIdToken;
    });

    test('is not sent when no source is set', () async {
      CloudFunctionsRest.idTokenSource = null;

      await functions.httpsCallable('greet').call<void>();

      expect(requests.single.headers, isNot(contains('Authorization')));
      expect(auth.askedFor, isEmpty);
    });

    test("of FirebaseAuth's user of the same app is sent over HTTPS", () async {
      await functions.httpsCallable('greet').call<void>();

      expect(requests.single.headers['Authorization'], 'Bearer id-token');
      expect(auth.askedFor, [functions.app.name]);
    });

    test('is read again at every call, so a renewed one is used', () async {
      var reads = 0;
      auth.signIn(() async => 'token-${++reads}');

      await functions.httpsCallable('greet').call<void>();
      await functions.httpsCallable('greet').call<void>();

      expect(
        [for (final request in requests) request.headers['Authorization']],
        ['Bearer token-1', 'Bearer token-2'],
      );
    });

    test('is no longer sent after a sign-out', () async {
      await functions.httpsCallable('greet').call<void>();
      auth.currentUser = null;
      await functions.httpsCallable('greet').call<void>();

      expect(requests.last.headers, isNot(contains('Authorization')));
    });

    test('comes from another source when one is set', () async {
      CloudFunctionsRest.idTokenSource = (_) async => 'other-token';

      await functions.httpsCallable('greet').call<void>();

      expect(requests.single.headers['Authorization'], 'Bearer other-token');
      expect(auth.askedFor, isEmpty);
    });

    test('is left out when nobody is signed in', () async {
      auth.currentUser = null;

      await functions.httpsCallable('greet').call<void>();

      expect(requests.single.headers, isNot(contains('Authorization')));
    });

    test('is sent to an emulator on this machine', () async {
      functions.useFunctionsEmulator('127.0.0.1', 5001);

      await functions.httpsCallable('greet').call<void>();

      expect(requests.single.headers['Authorization'], 'Bearer id-token');
    });

    test('is not sent in the clear to another machine', () async {
      functions.useFunctionsEmulator('192.168.1.10', 5001);

      await functions.httpsCallable('greet').call<void>();

      expect(requests.single.headers, isNot(contains('Authorization')));
    });

    test('is sent in the clear to another machine when allowed', () async {
      functions
        ..useFunctionsEmulator('192.168.1.10', 5001)
        ..allowInsecureTokenAttachment = true;

      await functions.httpsCallable('greet').call<void>();

      expect(requests.single.headers['Authorization'], 'Bearer id-token');
    });

    for (final (authCode, code) in [
      ('network-request-failed', 'unavailable'),
      ('user-token-expired', 'unauthenticated'),
    ]) {
      test('that fails with $authCode is $code, and nothing is sent', () async {
        auth.signIn(() async => throw FirebaseAuthException(code: authCode));

        final error = await failureOf(
          functions.httpsCallable('greet').call<void>(),
        );

        expect(error.code, code);
        expect(requests, isEmpty);
      });
    }

    for (final (exception, code) in [
      (http.ClientException('refused'), 'unavailable'),
      (const SocketException('refused'), 'unavailable'),
      (TimeoutException('too slow'), 'unavailable'),
      (MissingPluginException('no plugin'), 'unauthenticated'),
      (PlatformException(code: 'locked'), 'unauthenticated'),
    ]) {
      test('whose source throws a ${exception.runtimeType} is $code, and '
          'nothing is sent', () async {
        CloudFunctionsRest.idTokenSource = (_) async => throw exception;

        final error = await failureOf(
          functions.httpsCallable('greet').call<void>(),
        );

        expect(error.code, code);
        expect(error.message, contains('$exception'));
        expect(requests, isEmpty);
      });
    }

    test('whose source throws an Error fails with that same Error', () async {
      final bug = StateError('bug');
      CloudFunctionsRest.idTokenSource = (_) async => throw bug;

      await expectLater(
        functions.httpsCallable('greet').call<void>(),
        throwsA(same(bug)),
      );
    });
  });

  group('the warning about a missing source', () {
    late List<String?> printed;

    setUp(() {
      warnedOfMissingSource = false;
      printed = [];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add(message);
      addTearDown(() => debugPrint = original);
    });

    test('is printed once, and the calls still go out', () async {
      await functions.httpsCallable('greet').call<void>();
      await functions.httpsCallable('greet').call<void>();

      expect(printed.single, contains('CloudFunctionsRest.idTokenSource'));
      expect(requests, hasLength(2));
      expect(requests.first.headers, isNot(contains('Authorization')));
    });

    test('is printed for an address that may not carry a token', () async {
      functions.useFunctionsEmulator('192.168.1.10', 5001);

      await functions.httpsCallable('greet').call<void>();

      expect(printed.single, contains('CloudFunctionsRest.idTokenSource'));
      expect(requests, hasLength(1));
    });

    test('is not printed when a source is set', () async {
      CloudFunctionsRest.idTokenSource = (_) async => null;

      await functions.httpsCallable('greet').call<void>();

      expect(printed, isEmpty);
    });
  });

  group('the warning about a withheld token', () {
    late List<String?> printed;

    setUp(() {
      warnedOfWithheldToken = false;
      printed = [];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add(message);
      addTearDown(() => debugPrint = original);
      CloudFunctionsRest.idTokenSource = (_) async => 'id-token';
    });

    test('is printed once, and the calls still go out', () async {
      functions.useFunctionsEmulator('192.168.1.10', 5001);

      await functions.httpsCallable('greet').call<void>();
      await functions.httpsCallable('greet').call<void>();

      expect(
        printed.single,
        allOf(
          contains('192.168.1.10'),
          contains('allowInsecureTokenAttachment'),
        ),
      );
      expect(requests, hasLength(2));
      expect(requests.first.headers, isNot(contains('Authorization')));
    });

    test('is not printed when the token is sent', () async {
      await functions.httpsCallable('greet').call<void>();
      functions.useFunctionsEmulator('127.0.0.1', 5001);
      await functions.httpsCallable('greet').call<void>();
      functions
        ..useFunctionsEmulator('192.168.1.10', 5001)
        ..allowInsecureTokenAttachment = true;
      await functions.httpsCallable('greet').call<void>();

      expect(printed, isEmpty);
      expect(
        requests.map((request) => request.headers['Authorization']),
        everyElement('Bearer id-token'),
      );
    });

    test('is not printed when no source is set', () async {
      CloudFunctionsRest.idTokenSource = null;
      functions.useFunctionsEmulator('192.168.1.10', 5001);

      await functions.httpsCallable('greet').call<void>();

      expect(warnedOfWithheldToken, isFalse);
    });
  });

  group('the answer', () {
    test('is the result, readable with the types the plugin gives', () async {
      answer = (_) async => json({
        'result': {
          'codes': ['è', 'b'],
          'big': {
            '@type': 'type.googleapis.com/google.protobuf.Int64Value',
            'value': '9007199254740993',
          },
        },
      });

      final result = await functions
          .httpsCallable('greet')
          .call<Map<Object?, Object?>>();

      expect(result.data, {
        'codes': ['è', 'b'],
        'big': 9007199254740993,
      });
    });

    test('has a BigInt only for an unsigned integer above int64', () async {
      Map<String, String> uint64(String value) => {
        '@type': 'type.googleapis.com/google.protobuf.UInt64Value',
        'value': value,
      };
      answer = (_) async => json({
        'result': {
          'small': uint64('1'),
          'maxInt64': uint64('9223372036854775807'),
          'above': uint64('9223372036854775808'),
          'maxUint64': uint64('18446744073709551615'),
          'other': 'kept',
        },
      });

      final result = await functions
          .httpsCallable('greet')
          .call<Map<Object?, Object?>>();

      expect(result.data, {
        'small': 1,
        'maxInt64': 9223372036854775807,
        'above': BigInt.parse('9223372036854775808'),
        'maxUint64': BigInt.parse('18446744073709551615'),
        'other': 'kept',
      });
    });

    test('with an error carries its code, message and details', () async {
      answer = (_) async => json({
        'error': {
          'status': 'FAILED_PRECONDITION',
          'message': 'Sign in again.',
          'details': {'reason': 'recent-sign-in-required'},
        },
      }, 400);

      final error = await failureOf(
        functions.httpsCallable('greet').call<void>(),
      );

      expect(error.code, 'failed-precondition');
      expect(error.message, 'Sign in again.');
      expect(error.details, {'reason': 'recent-sign-in-required'});
    });

    test('with an error whose details cannot be read keeps its code and '
        'message', () async {
      answer = (_) async => json({
        'error': {
          'status': 'FAILED_PRECONDITION',
          'message': 'Sign in again.',
          'details': {
            'attempts': {
              '@type': 'type.googleapis.com/google.protobuf.Int64Value',
              'value': 'x',
            },
          },
        },
      }, 400);

      final error = await failureOf(
        functions.httpsCallable('greet').call<void>(),
      );

      expect(error.code, 'failed-precondition');
      expect(error.message, 'Sign in again.');
      expect(error.details, isNull);
    });

    test('with an error of an unknown status is internal', () async {
      answer = (_) async => json({
        'error': {'status': 'NEW_STATUS'},
      }, 500);

      final error = await failureOf(
        functions.httpsCallable('greet').call<void>(),
      );

      expect((error.code, error.message), ('internal', 'internal'));
    });

    const statuses = {
      302: 'unknown',
      400: 'invalid-argument',
      401: 'unauthenticated',
      403: 'permission-denied',
      404: 'not-found',
      409: 'aborted',
      429: 'resource-exhausted',
      499: 'cancelled',
      500: 'internal',
      501: 'unimplemented',
      503: 'unavailable',
      504: 'deadline-exceeded',
    };
    for (final MapEntry(key: status, value: code) in statuses.entries) {
      test('$status with a page that is not JSON is $code', () async {
        answer = (_) async => http.Response('<html></html>', status);

        final error = await failureOf(
          functions.httpsCallable('greet').call<void>(),
        );

        expect(error.code, code);
      });
    }

    for (final (name, body) in [
      ('no result', <String, Object?>{}),
      ('a list', <Object?>[]),
      (
        'an integer that is not one',
        {
          'result': {
            '@type': 'type.googleapis.com/google.protobuf.Int64Value',
            'value': 'x',
          },
        },
      ),
      (
        'an Int64Value above int64',
        {
          'result': {
            '@type': 'type.googleapis.com/google.protobuf.Int64Value',
            'value': '9223372036854775808',
          },
        },
      ),
      (
        'a UInt64Value above uint64',
        {
          'result': {
            '@type': 'type.googleapis.com/google.protobuf.UInt64Value',
            'value': '18446744073709551616',
          },
        },
      ),
      (
        'a negative UInt64Value',
        {
          'result': {
            '@type': 'type.googleapis.com/google.protobuf.UInt64Value',
            'value': '-1',
          },
        },
      ),
    ]) {
      test('200 with $name is internal', () async {
        answer = (_) async => json(body);

        final error = await failureOf(
          functions.httpsCallable('greet').call<void>(),
        );

        expect(error.code, 'internal');
      });
    }
  });

  test('a server that cannot be reached is unavailable', () async {
    answer = (_) async => throw http.ClientException('refused');

    final error = await failureOf(
      functions.httpsCallable('greet').call<void>(),
    );

    expect(error.code, 'unavailable');
  });

  group('a call over its timeout', () {
    Future<FirebaseFunctionsException> timeOut() => failureOf(
      functions
          .httpsCallable(
            'greet',
            options: HttpsCallableOptions(
              timeout: const Duration(milliseconds: 200),
            ),
          )
          .call<void>(),
    );

    test('is deadline-exceeded', () async {
      answer = (_) => Completer<http.Response>().future;

      expect((await timeOut()).code, 'deadline-exceeded');
    });

    test('while the ID token is read sends nothing afterwards', () async {
      final token = Completer<String?>();
      CloudFunctionsRest.idTokenSource = (_) => token.future;

      expect((await timeOut()).code, 'deadline-exceeded');
      token.complete('id-token');
      await pumpEventQueue();

      expect(requests, isEmpty);
    });

    for (final (name, partialAnswer) in [
      ('before the answer', ''),
      (
        'in the middle of the answer',
        'HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n{',
      ),
    ]) {
      test('$name closes the connection', () async {
        // The Flutter test binding, once another test initializes it, answers
        // every real request with a 400.
        final overrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = overrides);
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        final received = Completer<void>();
        final closed = Completer<void>();
        server.listen((socket) {
          addTearDown(socket.destroy);
          socket.listen(
            (_) {
              if (received.isCompleted) return;
              received.complete();
              socket.write(partialAnswer);
            },
            onDone: closed.complete,
            // A reset is a closed connection too.
            onError: (_) => closed.complete(),
            cancelOnError: true,
          );
        });
        final client = http.Client();
        addTearDown(client.close);
        FirebaseFunctionsPlatform.instance = CloudFunctionsRest(client: client);
        functions = FirebaseFunctions.instanceFor(
          app: functions.app,
          region: 'us-east1',
        )..useFunctionsEmulator('127.0.0.1', server.port);

        expect((await timeOut()).code, 'deadline-exceeded');

        expect(received.isCompleted, isTrue);
        await closed.future.timeout(const Duration(seconds: 2));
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
