// Runs inside a real desktop app, so Flutter's own plugin registrant is what
// installs the packages. Run it with `tool/smoke-test.sh linux|windows`.
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_firestore_desktop_rest/cloud_firestore_desktop_rest.dart';
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart'
    show FirebaseFirestorePlatform;
import 'package:cloud_functions/cloud_functions.dart';
import 'package:cloud_functions_desktop_rest/cloud_functions_desktop_rest.dart';
import 'package:cloud_functions_platform_interface/cloud_functions_platform_interface.dart'
    show FirebaseFunctionsPlatform;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_desktop_rest/firebase_auth_desktop_rest.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    show FirebaseAuthPlatform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_desktop_rest/firebase_core_desktop_rest.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    show FirebasePlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _host = String.fromEnvironment(
  'EMULATOR_HOST',
  defaultValue: '127.0.0.1',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late FirebaseFunctions functions;

  setUpAll(() async {
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: 'demo',
        appId: '1:0:web:0',
        messagingSenderId: '0',
        projectId: 'demo-desktop-rest',
      ),
    );
    functions = FirebaseFunctions.instanceFor(region: 'europe-west1')
      ..useFunctionsEmulator(_host, 5301);
    await FirebaseAuth.instance.useAuthEmulator(_host, 9399);
    FirebaseFirestore.instance.useFirestoreEmulator(_host, 8380);
    // An earlier run may have left its session.
    await FirebaseAuth.instance.signOut();
    CloudFunctionsRest.idTokenSource = (app) async =>
        await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();
    CloudFirestoreRest.idTokenSource = (app) async =>
        await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();
  });

  test('Flutter registered the packages of this platform', () {
    expect(FirebaseFunctionsPlatform.instance, isA<CloudFunctionsRest>());
    expect(
      FirebasePlatform.instance,
      Platform.isLinux
          ? isA<FirebaseCoreRest>()
          : isNot(isA<FirebaseCoreRest>()),
    );
    expect(
      FirebaseAuthPlatform.instance,
      Platform.isLinux
          ? isA<FirebaseAuthRest>()
          : isNot(isA<FirebaseAuthRest>()),
    );
    expect(
      FirebaseFirestorePlatform.instance,
      Platform.isLinux
          ? isA<CloudFirestoreRest>()
          : isNot(isA<CloudFirestoreRest>()),
    );
  });

  test('a callable answers', () async {
    final result = await functions
        .httpsCallable('echo')
        .call<Map<Object?, Object?>>({'text': 'è'});

    expect(result.data, {
      'received': {'text': 'è'},
    });
  });

  test('with nobody signed in the function refuses', () async {
    await expectLater(
      functions.httpsCallable('whoami').call<void>(),
      throwsA(
        isA<FirebaseFunctionsException>().having(
          (e) => e.code,
          'code',
          'unauthenticated',
        ),
      ),
    );
  });

  test('the session of firebase_auth identifies the caller', () async {
    final credential = await FirebaseAuth.instance.signInAnonymously();

    final result = await functions
        .httpsCallable('whoami')
        .call<Map<Object?, Object?>>();

    expect(result.data['uid'], credential.user!.uid);
  });

  test(
    'the signed-in user writes a document and reads it',
    () async {
      final credential = await FirebaseAuth.instance.signInAnonymously();
      final document = FirebaseFirestore.instance.doc(
        'users/${credential.user!.uid}',
      );

      await document.set({'text': 'è', 'at': FieldValue.serverTimestamp()});
      final snapshot = await document.get();

      expect(snapshot['text'], 'è');
      expect(snapshot['at'], isA<Timestamp>());
    },
    // Windows has the official plugin, which is not for these tests.
    skip: !Platform.isLinux,
  );
}
