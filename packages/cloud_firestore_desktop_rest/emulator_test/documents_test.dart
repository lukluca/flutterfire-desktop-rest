// The real protocol and Security Rules, against the Auth and Firestore
// emulators. Run it with `tool/emulator-tests.sh`.
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_firestore_desktop_rest/cloud_firestore_desktop_rest.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_desktop_rest/firebase_core_desktop_rest.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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
  late FirebaseFirestore firestore;
  late DocumentReference<Map<String, dynamic>> own;
  String? idToken;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    FirebaseCoreRest.registerWith();
    CloudFirestoreRest.registerWith();
    CloudFirestoreRest.idTokenSource = (_) async => idToken;
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: 'demo',
        appId: 'demo',
        messagingSenderId: '0',
        projectId: 'demo-desktop-rest',
      ),
    );
    firestore = FirebaseFirestore.instance
      ..useFirestoreEmulator('127.0.0.1', 8380);
  });

  // A new user each time, with a document that only that user can touch.
  setUp(() async {
    final user = await _signUpAnonymously();
    idToken = user.idToken;
    own = firestore.doc('users/${user.uid}');
  });

  Matcher failsWith(String code) =>
      throwsA(isA<FirebaseException>().having((e) => e.code, 'code', code));

  test('every type of value makes the round trip', () async {
    final data = {
      'string': 'è',
      'bool': true,
      'integer': 9223372036854775807,
      'double': 3.0,
      'infinity': double.infinity,
      'null': null,
      'list': [
        1,
        2.5,
        {'a': 'b'},
        null,
      ],
      'emptyList': <Object?>[],
      'map': {
        'nested': {'a.b': 1, '`': 2},
      },
      'emptyMap': <String, Object?>{},
      'timestamp': Timestamp(1769854830, 123456000),
      'past': Timestamp(-1, 500000000),
    };

    await own.set(data);
    final snapshot = await own.get();

    expect(snapshot.data(), data);
    expect(snapshot['double'], isA<double>());
  });

  test('NaN makes the round trip', () async {
    await own.set({'value': double.nan});

    expect((await own.get())['value'], isNaN);
  });

  test('an ID needs no care with its characters', () async {
    final document = own.collection('notes').doc('50% è:batchGet?a=b#c d');

    await document.set({'a': 1});

    expect((await document.get()).data(), {'a': 1});
  });

  test('the server sets its timestamps', () async {
    final before = DateTime.now().subtract(const Duration(minutes: 1));

    await own.set({
      'at': FieldValue.serverTimestamp(),
      'login': {'last': FieldValue.serverTimestamp(), 'count': 1},
      r'a.b`\c è': FieldValue.serverTimestamp(),
    });
    final data = (await own.get()).data()!;

    final at = data['at'] as Timestamp;
    expect(at.toDate().isAfter(before), isTrue);
    expect(data, {
      'at': at,
      'login': {'last': at, 'count': 1},
      r'a.b`\c è': at,
    });
  });

  test('set replaces the whole document', () async {
    await own.set({'a': 1, 'b': 2});
    await own.set({'b': 3});

    expect((await own.get()).data(), {'b': 3});
  });

  test('a document without fields exists', () async {
    await own.set({});

    final snapshot = await own.get();
    expect(snapshot.exists, isTrue);
    expect(snapshot.data(), isEmpty);
  });

  test('a deleted document does not exist', () async {
    await own.set({'a': 1});
    await own.delete();

    final snapshot = await own.get();
    expect(snapshot.exists, isFalse);
    expect(snapshot.data(), isNull);
  });

  test('a document that was never there can be deleted', () => own.delete());

  test('the rules refuse the document of somebody else', () async {
    final other = firestore.doc('users/somebody-else');

    await expectLater(other.set({'a': 1}), failsWith('permission-denied'));
    await expectLater(other.get(), failsWith('permission-denied'));
    await expectLater(other.delete(), failsWith('permission-denied'));
  });

  test('without a user the public documents can only be read', () async {
    final document = firestore.collection('public').doc();
    await document.set({'text': 'hello'});
    idToken = null;

    expect((await document.get()).data(), {'text': 'hello'});
    await expectLater(document.set({}), failsWith('permission-denied'));
  });

  test('a list inside a list is refused by the server', () {
    expect(
      own.set({
        'list': [
          [1],
        ],
      }),
      failsWith('invalid-argument'),
    );
  });
}
