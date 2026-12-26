// The real protocol, against the functions of `emulator/functions`. Run it
// with `tool/emulator-tests.sh`.
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:cloud_functions_desktop_rest/cloud_functions_desktop_rest.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_desktop_rest/firebase_core_desktop_rest.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../test/fake_auth.dart';

Future<({String uid, String idToken})> _signUpAnonymously() async {
  final response = await http.post(
    Uri.parse(
      'http://127.0.0.1:9399/identitytoolkit.googleapis.com/v1/accounts:signUp'
      '?key=demo',
    ),
    headers: {'Content-Type': 'application/json'},
    body: jsonEncode({'returnSecureToken': true}),
  );
  final body = jsonDecode(response.body) as Map<String, Object?>;
  return (uid: body['localId']! as String, idToken: body['idToken']! as String);
}

void main() {
  late FirebaseFunctions functions;
  late FakeAuthPlatform auth;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    FirebaseCoreRest.registerWith();
    CloudFunctionsRest.registerWith();
    CloudFunctionsRest.idTokenSource = firebaseAuthIdToken;
    auth = FakeAuthPlatform.install();
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: 'demo',
        appId: 'demo',
        messagingSenderId: '0',
        projectId: 'demo-desktop-rest',
      ),
    );
    functions = FirebaseFunctions.instanceFor(region: 'europe-west1')
      ..useFunctionsEmulator('127.0.0.1', 5301);
  });

  setUp(() => auth.currentUser = null);

  Matcher failsWith(String code) => throwsA(
    isA<FirebaseFunctionsException>().having((e) => e.code, 'code', code),
  );

  test('data makes the round trip', () async {
    const data = {
      'text': 'è',
      'list': [1, 2.5, true, null],
    };

    final result = await functions
        .httpsCallable('echo')
        .call<Map<Object?, Object?>>(data);

    final received = result.data['received']! as Map<Object?, Object?>;
    expect(received['text'], 'è');
    expect(received['list'], [1, 2.5, true, null]);
  });

  test('the ID token identifies the caller', () async {
    final user = await _signUpAnonymously();
    auth.signIn(() async => user.idToken);

    final result = await functions
        .httpsCallable('whoami')
        .call<Map<Object?, Object?>>();

    expect(result.data['uid'], user.uid);
  });

  test('without a session the function sees nobody', () {
    expect(
      functions.httpsCallable('whoami').call<void>(),
      failsWith('unauthenticated'),
    );
  });

  test('an HttpsError keeps its code, message and details', () async {
    await expectLater(
      functions.httpsCallable('refuse').call<void>(),
      throwsA(
        isA<FirebaseFunctionsException>()
            .having((e) => e.code, 'code', 'failed-precondition')
            .having((e) => e.message, 'message', 'Not now.')
            .having((e) => e.details, 'details', {'reason': 'test'}),
      ),
    );
  });

  test('any other error is internal', () {
    expect(
      functions.httpsCallable('crash').call<void>(),
      failsWith('internal'),
    );
  });

  test('a function that does not exist is not-found', () {
    expect(
      functions.httpsCallable('missing').call<void>(),
      failsWith('not-found'),
    );
  });
}
