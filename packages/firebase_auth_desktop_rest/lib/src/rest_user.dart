part of 'firebase_auth_rest.dart';

/// The user of a [Session], with the profile it had when this was created.
class _RestUser extends UserPlatform {
  _RestUser(this._auth, this._session)
    : super(_auth, _RestMultiFactor(_auth, _session), _session.describeUser());

  final FirebaseAuthRest _auth;
  final Session _session;

  /// The session, if this user is still the one signed in.
  Session get _current => _auth._isCurrent(_session)
      ? _session
      : throw localError('no-current-user', 'This user is not signed in.');

  @override
  Future<String?> getIdToken(bool forceRefresh) async =>
      await _auth._idToken(_current, refresh: forceRefresh);

  @override
  Future<IdTokenResult> getIdTokenResult(bool forceRefresh) async {
    await _auth._idToken(_current, refresh: forceRefresh);
    return IdTokenResult(_session.describeToken());
  }

  @override
  Future<void> reload() async {
    await _auth._readAccount(_current);
    _auth._publish(_session);
  }

  @override
  Future<void> delete() async {
    await _auth._callAs(_current, 'delete');
    _auth._close(_session);
  }

  /// Reads the account again after a change to it. The new tokens, if
  /// [ofToken], are made known even if that fails: the old ones may be revoked.
  Future<void> _readAgain({required bool ofToken}) async {
    try {
      await _auth._readAccount(_session);
    } finally {
      _auth._publish(_session, ofToken: ofToken);
    }
  }

  Future<void> _update(Map<String, Object?> changes) =>
      _changeAccount('update', {...changes, 'returnSecureToken': true});

  /// Changes the account with a call to [method].
  Future<void> _changeAccount(String method, Map<String, Object?> body) async {
    final session = _current;
    final response = await _auth._change(
      session,
      (idToken) => _auth._api.accounts(method, {
        ...body,
        'idToken': idToken,
        'tenantId': session.tenantId,
      }),
    );
    await _readAgain(ofToken: response.containsKey('idToken'));
  }

  @override
  Future<void> updateProfile(Map<String, String?> profile) async {
    const attributes = {
      'displayName': ('displayName', 'DISPLAY_NAME'),
      'photoURL': ('photoUrl', 'PHOTO_URL'),
    };
    final changes = <String, Object?>{};
    final deleted = <String>[];
    for (final MapEntry(:key, :value) in profile.entries) {
      final (field, attribute) = attributes[key]!;
      value == null || value.isEmpty
          ? deleted.add(attribute)
          : changes[field] = value;
    }
    if (deleted.isNotEmpty) changes['deleteAttribute'] = deleted;
    if (changes.isNotEmpty) await _update(changes);
  }

  @override
  Future<void> updatePassword(String newPassword) =>
      _update({'password': newPassword});

  @override
  Future<void> sendEmailVerification(
    ActionCodeSettings? actionCodeSettings,
  ) async {
    await _auth._callAs(_current, 'sendOobCode', {
      ...FirebaseAuthRest._settings(actionCodeSettings),
      'requestType': 'VERIFY_EMAIL',
    });
  }

  @override
  Future<void> verifyBeforeUpdateEmail(
    String newEmail, [
    ActionCodeSettings? actionCodeSettings,
  ]) async {
    await _auth._callAs(_current, 'sendOobCode', {
      ...FirebaseAuthRest._settings(actionCodeSettings),
      'requestType': 'VERIFY_AND_CHANGE_EMAIL',
      'newEmail': newEmail,
    });
  }

  @override
  Future<UserCredentialPlatform> linkWithCredential(
    AuthCredential credential,
  ) async {
    final session = _current;
    // Another device may have changed the account.
    await _auth._readAccount(session);
    if (session.isLinkedTo(credential.providerId)) {
      throw localError(
        'provider-already-linked',
        'The account already has a credential of ${credential.providerId}.',
      );
    }
    final response = await _auth._change(
      session,
      (idToken) => _auth._exchange(
        credential,
        linkTo: idToken,
        tenantId: session.tenantId,
      ),
    );
    await _readAgain(ofToken: response.containsKey('idToken'));
    return _credentialOf(response, credential.providerId);
  }

  @override
  Future<UserPlatform> unlink(String providerId) async {
    final session = _current;
    await _auth._readAccount(session);
    if (!session.isLinkedTo(providerId)) {
      throw localError(
        'no-such-provider',
        'The account has no credential of $providerId.',
      );
    }
    await _update({
      'deleteProvider': [providerId],
    });
    return _RestUser(_auth, session);
  }

  @override
  Future<UserCredentialPlatform> reauthenticateWithCredential(
    AuthCredential credential,
  ) async {
    final session = _current;
    final Map<String, Object?> response;
    try {
      response = await _auth._exchange(
        credential,
        tenantId: session.tenantId,
        create: false,
      );
    } on FirebaseAuthException catch (error) {
      // The credential is of nobody. These are the codes of EMAIL_NOT_FOUND
      // and USER_NOT_FOUND.
      if (const {'user-not-found', 'user-token-expired'}.contains(error.code)) {
        throw _mismatch;
      }
      rethrow;
    }
    return await _reauthenticated(response, credential.providerId);
  }

  static FirebaseAuthException get _mismatch => localError(
    'user-mismatch',
    'The credential does not belong to this user.',
  );

  Future<UserCredentialPlatform> _reauthenticated(
    Map<String, Object?> response,
    String providerId,
  ) async {
    _auth._checkSecondFactor(
      response,
      tenantId: _session.tenantId,
      complete: (response) => _reauthenticated(response, providerId),
    );
    if (Session.of(response).uid != _session.uid) throw _mismatch;
    await _readAgain(ofToken: _session.takeTokens(response));
    return _credentialOf(response, providerId);
  }

  UserCredentialPlatform _credentialOf(
    Map<String, Object?> response,
    String providerId,
  ) => _auth._credential(response, providerId: providerId, isNewUser: false);
}
