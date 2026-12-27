// The Secret Service of a real keyring, which must be unlocked and have a
// default collection. Run it with `tool/keyring-tests.sh`.
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:firebase_auth_desktop_rest/src/keyring.dart';
import 'package:firebase_auth_desktop_rest/src/session.dart';
import 'package:firebase_auth_desktop_rest/src/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

const Map<String, Object?> _json = {
  'uid': 'ada',
  'refreshToken': 'refresh',
  // The claims are {}.
  'idToken': 'e30.e30.',
  'expiresAt': 0,
  'account': <String, Object?>{'email': 'ada@example.com'},
};

/// Locks the default collection.
Future<void> _lock() async {
  final client = DBusClient.session();
  final service = DBusRemoteObject(
    client,
    name: 'org.freedesktop.secrets',
    path: DBusObjectPath('/org/freedesktop/secrets'),
  );
  Future<DBusValue> call(String method, DBusValue value) async =>
      (await service.callMethod('org.freedesktop.Secret.Service', method, [
        value,
      ])).returnValues.first;
  final collection = await call('ReadAlias', const DBusString('default'));
  await call('Lock', DBusArray.objectPath([collection.asObjectPath()]));
  await client.close();
}

void main() {
  final throwsKeyringException = throwsA(isA<KeyringException>());

  test('a key is made once, and is another for each app', () async {
    final keyring = SecretServiceKeyring(executable: '/opt/one');
    expect(await keyring.key(create: false), isNull);

    final key = await keyring.key(create: true);

    expect(key, hasLength(32));
    expect(await keyring.key(create: true), key);
    final again = SecretServiceKeyring(executable: '/other/one');
    expect(await again.key(create: false), key);
    final other = SecretServiceKeyring(executable: '/opt/two');
    expect(await other.key(create: false), isNull);
    expect(await other.key(create: true), isNot(key));
  });

  test('a session is read after a restart', () async {
    final directory = Directory.systemTemp.createTempSync('keyring_test');
    addTearDown(() => directory.deleteSync(recursive: true));
    SessionStore store() => SessionStore(
      directory: directory,
      keyring: SecretServiceKeyring(executable: 'store'),
    );

    await store().write('key', Session.fromJson(_json)!);

    expect((await store().read('key'))!.toJson(), _json);
    final file = directory.listSync().single as File;
    expect(
      String.fromCharCodes(file.readAsBytesSync()),
      isNot(contains('ada')),
    );
  });

  test('without a bus it fails', () async {
    final keyring = SecretServiceKeyring(address: 'unix:path=/nowhere/bus');

    await expectLater(keyring.key(create: true), throwsA(isA<Exception>()));
  });

  // The last one: nothing here can unlock it again.
  test('once locked it fails, without asking for the password', () async {
    final keyring = SecretServiceKeyring(executable: 'locked');
    await keyring.key(create: true);
    await _lock();

    await expectLater(keyring.key(create: false), throwsKeyringException);
    await expectLater(keyring.key(create: true), throwsKeyringException);
    await expectLater(
      SecretServiceKeyring(executable: 'new').key(create: true),
      throwsKeyringException,
    );
  });
}
