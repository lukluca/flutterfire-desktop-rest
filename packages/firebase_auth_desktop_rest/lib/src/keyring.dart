import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';

/// Keeps the key that the sessions are encrypted with.
abstract interface class Keyring {
  /// The key, `null` if there is none. With [create] a new one is made, and
  /// kept, if there is none.
  ///
  /// It throws if the keyring cannot be used, and never asks the user anything.
  Future<Uint8List?> key({required bool create});
}

/// The keyring cannot be used now.
class KeyringException implements Exception {
  /// Creates the exception.
  const KeyringException(this.message);

  /// The reason.
  final String message;

  @override
  String toString() => message;
}

/// The keyring of the desktop, such as GNOME Keyring or KWallet, over the
/// Secret Service API: https://specifications.freedesktop.org/secret-service.
class SecretServiceKeyring implements Keyring {
  /// Keeps a key for [executable], on the bus at `address`: by default this
  /// executable, and the session bus.
  SecretServiceKeyring({String? executable, this._address})
    : _executable = executable ?? Platform.resolvedExecutable;

  final String _executable;
  final String? _address;

  static const _length = 32;
  static const _bus = 'org.freedesktop.secrets';
  static const _service = 'org.freedesktop.Secret.Service';
  static const _collection = 'org.freedesktop.Secret.Collection';
  static const _item = 'org.freedesktop.Secret.Item';
  static final _nowhere = DBusObjectPath('/');

  String get _name => _executable.split('/').last;

  DBusDict get _attributes => DBusDict(DBusSignature('s'), DBusSignature('s'), {
    const DBusString('xdg:schema'): const DBusString(
      'dev.pub.firebase_auth_desktop_rest',
    ),
    const DBusString('executable'): DBusString(_name),
  });

  @override
  Future<Uint8List?> key({required bool create}) async {
    final address = _address;
    final client = address == null
        ? DBusClient.session(introspectable: false)
        : DBusClient(DBusAddress(address), introspectable: false);
    try {
      final service = _object(client, '/org/freedesktop/secrets');
      final [_, session] = await _call(service, _service, 'OpenSession', [
        // The bus is private to the user of the system.
        const DBusString('plain'),
        const DBusVariant(DBusString('')),
      ], 'vo');
      final [unlocked, locked] = await _call(service, _service, 'SearchItems', [
        _attributes,
      ], 'aoao');
      if (unlocked.asObjectPathArray().firstOrNull case final path?) {
        final [secret] = await _call(
          DBusRemoteObject(client, name: _bus, path: path),
          _item,
          'GetSecret',
          [session],
          '(oayays)',
        );
        final key = secret.asStruct()[2].asByteArray().toList();
        // Never replaced here: it may be the fault of the keyring.
        if (key.length != _length) {
          throw const KeyringException('The key in the keyring is damaged');
        }
        return Uint8List.fromList(key);
      }
      if (locked.asObjectPathArray().isNotEmpty) throw _locked;
      return create ? await _create(client, service, session) : null;
    } finally {
      await client.close();
    }
  }

  Future<Uint8List> _create(
    DBusClient client,
    DBusRemoteObject service,
    DBusValue session,
  ) async {
    final [path] = await _call(service, _service, 'ReadAlias', [
      const DBusString('default'),
    ], 'o');
    if (path == _nowhere) {
      throw const KeyringException('There is no default keyring');
    }
    final collection = DBusRemoteObject(
      client,
      name: _bus,
      path: path.asObjectPath(),
    );
    final isLocked = await collection.getProperty(
      _collection,
      'Locked',
      signature: DBusSignature('b'),
    );
    if (isLocked.asBoolean()) throw _locked;

    final random = Random.secure();
    final key = Uint8List.fromList([
      for (var i = 0; i < _length; i++) random.nextInt(256),
    ]);
    final [item, _] = await _call(collection, _collection, 'CreateItem', [
      DBusDict.stringVariant({
        '$_item.Label': DBusString('Firebase session of $_name'),
        '$_item.Attributes': _attributes,
      }),
      DBusStruct([
        session,
        DBusArray.byte(const []),
        DBusArray.byte(key),
        const DBusString('application/octet-stream'),
      ]),
      const DBusBoolean(true),
    ], 'oo');
    // A prompt would be needed.
    if (item == _nowhere) throw _locked;
    return key;
  }

  static const _locked = KeyringException('The keyring is locked');

  static DBusRemoteObject _object(DBusClient client, String path) =>
      DBusRemoteObject(client, name: _bus, path: DBusObjectPath(path));

  static Future<List<DBusValue>> _call(
    DBusRemoteObject object,
    String interface,
    String method,
    List<DBusValue> values,
    String signature,
  ) async => (await object.callMethod(
    interface,
    method,
    values,
    replySignature: DBusSignature(signature),
  )).returnValues;
}
