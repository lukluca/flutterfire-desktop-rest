import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_desktop_rest/firebase_core_desktop_rest.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    show FirebasePlatform;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

FirebaseOptions _options({
  String apiKey = 'key',
  String? storageBucket,
  String? databaseURL,
}) => FirebaseOptions(
  databaseURL: databaseURL,
  apiKey: apiKey,
  appId: 'app',
  messagingSenderId: '0',
  projectId: 'demo-project',
  storageBucket: storageBucket,
);

Matcher _firebaseError(String code) =>
    throwsA(isA<FirebaseException>().having((e) => e.code, 'code', code));

void main() {
  setUp(() {
    FirebaseCoreRest.registerWith();
    Firebase.delegatePackingProperty = FirebasePlatform.instance;
  });

  test('initializes the default app and hands back its options', () async {
    final app = await Firebase.initializeApp(options: _options());

    expect(app.name, defaultFirebaseAppName);
    expect(Firebase.app().options.projectId, 'demo-project');
    expect(Firebase.apps, hasLength(1));
  });

  test('an app that was never initialized is a no-app error', () {
    expect(Firebase.app, _firebaseError('no-app'));
  });

  test('without options the default app cannot be initialized', () {
    expect(Firebase.initializeApp(), _firebaseError('not-initialized'));
  });

  test('a second initialization with the same options returns the app '
      'already there', () async {
    await Firebase.initializeApp(options: _options(storageBucket: 'bucket'));

    final again = await Firebase.initializeApp(options: _options());

    expect(again.options.storageBucket, 'bucket');
    expect(Firebase.apps, hasLength(1));
  });

  for (final (name, options) in [
    ('API key', _options(apiKey: 'other', storageBucket: 'bucket')),
    ('storage bucket', _options(storageBucket: 'other')),
    ('database', _options(databaseURL: 'https://other.example.com')),
  ]) {
    test('a second initialization with another $name is refused', () async {
      await Firebase.initializeApp(options: _options(storageBucket: 'bucket'));

      expect(
        Firebase.initializeApp(options: options),
        _firebaseError('duplicate-app'),
      );
    });
  }

  test('a named app can be deleted, the default one cannot', () async {
    final main = await Firebase.initializeApp(options: _options());
    final named = await Firebase.initializeApp(
      name: 'second',
      options: _options(),
    );

    await named.delete();

    expect(() => Firebase.app('second'), _firebaseError('no-app'));
    await expectLater(main.delete(), throwsA(isA<FirebaseException>()));
    expect(Firebase.apps, hasLength(1));
  });

  group('initializers', () {
    tearDown(FirebaseCoreRest.initializers.clear);

    test('are waited for, also by a second initialization', () async {
      final prepared = Completer<void>();
      final names = <String>[];
      FirebaseCoreRest.initializers.add((app) {
        names.add(app.name);
        return prepared.future;
      });
      var completed = 0;

      final both = [
        for (var i = 0; i < 2; i++)
          Firebase.initializeApp(
            options: _options(),
          ).whenComplete(() => completed++),
      ];
      await pumpEventQueue();
      expect(completed, 0);
      prepared.complete();
      await Future.wait(both);

      expect(names, [defaultFirebaseAppName]);
      expect(Firebase.apps, hasLength(1));
    });

    test('that fail are reported and do not prevent the others', () async {
      final reported = <Object>[];
      final original = FlutterError.onError;
      FlutterError.onError = (details) => reported.add(details.exception);
      addTearDown(() => FlutterError.onError = original);
      var prepared = false;
      FirebaseCoreRest.initializers
        ..add((_) => throw StateError('broken'))
        ..add((_) async => prepared = true);

      await Firebase.initializeApp(options: _options());

      expect(reported.single, isA<StateError>());
      expect(prepared, isTrue);
    });
  });

  test('data collection is off and its switches do nothing', () async {
    final app = await Firebase.initializeApp(options: _options());

    await app.setAutomaticDataCollectionEnabled(true);
    await app.setAutomaticResourceManagementEnabled(true);

    expect(app.isAutomaticDataCollectionEnabled, isFalse);
  });
}
