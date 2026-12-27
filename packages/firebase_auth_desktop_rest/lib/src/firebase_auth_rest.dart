import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth_desktop_rest/src/auth_api.dart';
import 'package:firebase_auth_desktop_rest/src/auth_errors.dart';
import 'package:firebase_auth_desktop_rest/src/otp_app.dart';
import 'package:firebase_auth_desktop_rest/src/session.dart';
import 'package:firebase_auth_desktop_rest/src/session_store.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

part 'multi_factor.dart';
part 'rest_user.dart';

/// What happened to the current user: `user` is the one after the change.
typedef _Change = ({UserPlatform? user, bool ofUser, bool ofToken});

/// A [FirebaseAuthPlatform] that talks to the REST APIs of Firebase
/// Authentication.
///
/// Not supported: sign-in that opens a browser window and phone numbers, also
/// as a second factor. Their methods throw an `UnimplementedError`.
class FirebaseAuthRest extends FirebaseAuthPlatform {
  /// Creates the implementation. In tests [client] replaces the HTTP client,
  /// and [sessions] the directory where the sessions are kept.
  FirebaseAuthRest({http.Client? client, Directory? sessions})
    : this._(
        null,
        client == null ? http.Client.new : () => client,
        SessionStore(sessions),
      );

  FirebaseAuthRest._(FirebaseApp? app, this._openClient, this._store)
    : super(appInstance: app);

  /// Makes this the implementation `FirebaseAuth` uses. Called by Flutter's
  /// generated plugin registrant.
  static void registerWith() {
    FirebaseAuthPlatform.instance = FirebaseAuthRest();
    TotpMultiFactorGeneratorPlatform.instance = _RestTotpMultiFactorGenerator();
  }

  final http.Client Function() _openClient;
  final SessionStore _store;

  /// Opened at the first request: [registerWith] runs before `main()`, where
  /// the app may set the `HttpOverrides` that a client reads when created.
  late final http.Client _client = _openClient();

  late final AuthApi _api = AuthApi(app.options.apiKey, () => _client);

  final _changes = StreamController<_Change>.broadcast();
  Session? _session;
  _RestUser? _currentUser;
  bool _persistent = true;

  /// How many times an account was looked up. It is not kept by the session,
  /// because a new sign-in of the same user is merged into the current one.
  int _lookups = 0;

  @override
  FirebaseAuthPlatform delegateFor({required FirebaseApp app}) =>
      FirebaseAuthRest._(app, () => _client, _store).._restore();

  /// The current user is read from the disk, not received from the platform.
  @override
  FirebaseAuthPlatform setInitialValues({
    InternalUserDetails? currentUser,
    String? languageCode,
  }) => this;

  @override
  Future<void> dispose() => _changes.close();

  // The session.

  /// The sessions of an emulator are kept apart from the real ones.
  String get _storeKey {
    final emulator = _api.emulator;
    final origin = emulator == null ? '' : '@${emulator.host}:${emulator.port}';
    return '${_api.apiKey}:${app.name}$origin';
  }

  void _restore() {
    final previous = _session?.uid;
    final session = _persistent ? _store.read(_storeKey) : null;
    _session = session;
    _currentUser = session == null ? null : _RestUser(this, session);
    if (previous != session?.uid) {
      _changes.add((user: _currentUser, ofUser: true, ofToken: true));
    }
  }

  void _save() {
    final session = _session;
    session == null || !_persistent
        ? _store.delete(_storeKey)
        : _store.write(_storeKey, session);
  }

  bool _isCurrent(Session session) =>
      identical(session, _session) && !_changes.isClosed;

  /// Makes a change of [session] known, unless somebody else signed in, or the
  /// user signed out, while it was being made.
  void _publish(Session session, {bool ofUser = false, bool ofToken = false}) {
    if (!_isCurrent(session)) return;
    _currentUser = _RestUser(this, session);
    _save();
    _changes.add((user: _currentUser, ofUser: ofUser, ofToken: ofToken));
  }

  void _close(Session? session) {
    if (session == null || !_isCurrent(session)) return;
    _session = null;
    _currentUser = null;
    _save();
    _changes.add((user: null, ofUser: true, ofToken: true));
  }

  /// Whether [error] says that the tokens of the user are no longer valid.
  static bool _isRefusal(FirebaseAuthException error) =>
      const {'user-disabled', 'user-token-expired'}.contains(error.code);

  /// Whether [session], after the server refused its tokens, goes on with other
  /// ones: [replaced] tells if it has them.
  ///
  /// The refusal can arrive before the answer to the change of password that
  /// caused it, which brings the new tokens: that answer is waited for.
  Future<bool> _goesOn(Session session, bool Function() replaced) async {
    if (!replaced()) await session.changesDone;
    return replaced() && _isCurrent(session);
  }

  /// Runs [request] with the ID token of [session], which ends if the server
  /// refuses it.
  ///
  /// If the session receives another token in the meantime, as after a
  /// change of password, only the old one was refused: the request is repeated
  /// with the new one.
  Future<T> _onBehalfOf<T>(
    Session session,
    Future<T> Function(String idToken) request,
  ) async {
    while (true) {
      final idToken = await _idToken(session);
      try {
        return await request(idToken);
      } on FirebaseAuthException catch (error) {
        if (!_isRefusal(error)) rethrow;
        if (!await _goesOn(session, () => session.idToken != idToken)) {
          _close(session);
          rethrow;
        }
      }
    }
  }

  Future<String> _idToken(Session session, {bool refresh = false}) async {
    if (refresh || session.isExpiring) {
      await (session.refreshing ??= _refresh(
        session,
      ).whenComplete(() => session.refreshing = null));
    }
    return session.idToken;
  }

  Future<void> _refresh(Session session) async {
    final before = session.refreshToken;
    final Map<String, Object?> response;
    try {
      response = await _api.refresh(before);
    } on FirebaseAuthException catch (error) {
      if (!_isRefusal(error)) rethrow;
      // Only the old token was refused: the newer ones are the result.
      if (await _goesOn(session, () => session.refreshToken != before)) return;
      _close(session);
      rethrow;
    }
    // Another request, such as a change of password, may have brought newer
    // tokens in the meantime.
    if (session.refreshToken != before) return;
    if (!session.takeTokens(response)) {
      throw localError('internal-error', 'The server sent no tokens.');
    }
    _publish(session, ofToken: true);
  }

  /// Like [_onBehalfOf], for a [request] whose answer can carry new tokens.
  /// They are taken at once: the old ones may be revoked.
  Future<Map<String, Object?>> _change(
    Session session,
    Future<Map<String, Object?>> Function(String idToken) request,
  ) => _onBehalfOf(
    session,
    (idToken) => session.during(
      request(idToken).then((response) {
        session.takeTokens(response);
        return response;
      }),
    ),
  );

  /// Calls `accounts:<method>` with the ID token of [session].
  Future<Map<String, Object?>> _callAs(
    Session session,
    String method, [
    Map<String, Object?> body = const {},
  ]) => _onBehalfOf(
    session,
    (idToken) => _api.accounts(method, {
      ...body,
      'idToken': idToken,
      'tenantId': session.tenantId,
    }),
  );

  Future<void> _readAccount(Session session) => _onBehalfOf(session, (
    idToken,
  ) async {
    // Numbered when sent: the answers can come in another order.
    final lookup = ++_lookups;
    final response = await _api.accounts('lookup', {
      'idToken': idToken,
      'tenantId': session.tenantId,
    });
    if (response case {'users': [final Map<String, Object?> account, ...]}) {
      session.takeAccount(account, lookup: lookup);
    } else {
      throw authError('USER_NOT_FOUND');
    }
  });

  /// Calls an `accounts` method that does not need a user.
  Future<Map<String, Object?>> _call(
    String method,
    Map<String, Object?> body,
  ) => _api.accounts(method, {...body, 'tenantId': tenantId});

  /// Throws if [response], of a sign-in in [tenantId], says that the second
  /// factor is needed. The exception has what it takes to go on: [complete]
  /// receives the answer that the sign-in would have had without it.
  void _checkSecondFactor(
    Map<String, Object?> response, {
    required String? tenantId,
    required Future<UserCredentialPlatform> Function(Map<String, Object?>)
    complete,
  }) {
    final pending = response['mfaPendingCredential'];
    if (pending == null || response['idToken'] != null) return;
    // Only those that can be used here.
    final hints = _factorsOf(
      response['mfaInfo'],
    ).whereType<TotpMultiFactorInfo>().toList();
    const code = 'second-factor-required';
    if (hints.isEmpty) {
      throw localError(
        code,
        'This account needs a second factor that firebase_auth_desktop_rest '
        'does not support: only TOTP is.',
      );
    }
    throw FirebaseAuthMultiFactorExceptionPlatform(
      code: code,
      message: 'This account needs a second factor to sign in.',
      email: response['email'] as String?,
      tenantId: tenantId,
      resolver: _RestMultiFactorResolver(
        hints,
        finalize: (assertion) async {
          final tokens = await _api.accounts('mfaSignIn:finalize', {
            'mfaPendingCredential': pending,
            'mfaEnrollmentId': assertion.enrollmentId,
            'totpVerificationInfo': {'verificationCode': assertion.code},
            'tenantId': tenantId,
          });
          return await complete(
            {...response, ...tokens}..remove('mfaPendingCredential'),
          );
        },
      ),
    );
  }

  /// Signs in the user of [response].
  Future<UserCredentialPlatform> _open(
    Map<String, Object?> response, {
    String? providerId,
    bool? isNewUser,
  }) async {
    _checkSecondFactor(
      response,
      tenantId: tenantId,
      complete: (response) =>
          _open(response, providerId: providerId, isNewUser: isNewUser),
    );
    final opened = Session.of(response);
    await _readAccount(opened);
    final current = _session;
    final sameUser = current != null && current.uid == opened.uid;
    // The `User` objects the app already holds stay valid.
    sameUser ? current.adopt(opened) : _session = opened;
    _publish(_session!, ofUser: !sameUser, ofToken: true);
    return _credential(response, providerId: providerId, isNewUser: isNewUser);
  }

  UserCredentialPlatform _credential(
    Map<String, Object?> response, {
    String? providerId,
    bool? isNewUser,
  }) => _RestUserCredential(
    auth: this,
    user: _currentUser,
    credential: _oauthCredentialOf(response),
    additionalUserInfo: AdditionalUserInfo(
      isNewUser: isNewUser ?? response['isNewUser'] == true,
      providerId: providerId ?? response['providerId'] as String?,
      profile: _profileOf(response),
      username: response['screenName'] as String?,
    ),
  );

  static Map<String, dynamic>? _profileOf(Map<String, Object?> response) {
    final raw = response['rawUserInfo'];
    if (raw is! String) return null;
    try {
      final profile = jsonDecode(raw);
      return profile is Map<String, dynamic> ? profile : null;
    } on FormatException {
      return null;
    }
  }

  static AuthCredential? _oauthCredentialOf(Map<String, Object?> response) {
    final providerId = response['providerId'];
    final idToken = response['oauthIdToken'] as String?;
    final accessToken = response['oauthAccessToken'] as String?;
    if (providerId is! String || (idToken ?? accessToken) == null) return null;
    return OAuthProvider(providerId).credential(
      signInMethod: providerId,
      idToken: idToken,
      accessToken: accessToken,
      secret: response['oauthTokenSecret'] as String?,
    );
  }

  /// Exchanges [credential] for the answer of a sign-in. With [linkTo], the ID
  /// token of a user, the credential is added to that account instead. Without
  /// [create] an unknown user is an error.
  Future<Map<String, Object?>> _exchange(
    AuthCredential credential, {
    String? linkTo,
    String? tenantId,
    bool create = true,
  }) async {
    Future<Map<String, Object?>> call(
      String method,
      Map<String, Object?> body,
    ) => _api.accounts(method, {
      ...body,
      'idToken': linkTo,
      'tenantId': tenantId,
      'returnSecureToken': true,
    });

    switch (credential) {
      case EmailAuthCredential(:final email, :final emailLink?):
        return await call('signInWithEmailLink', {
          'email': email,
          'oobCode': _codeOf(emailLink),
        });
      case EmailAuthCredential(:final email, :final password):
        return await call(linkTo == null ? 'signInWithPassword' : 'signUp', {
          'email': email,
          'password': password,
        });
      case OAuthCredential(:final idToken, :final accessToken)
          when (idToken ?? accessToken) != null:
        final response = await call('signInWithIdp', {
          'requestUri': 'http://localhost',
          'returnIdpCredential': true,
          'autoCreate': create,
          'postBody': Uri(
            queryParameters: {
              'providerId': credential.providerId,
              'id_token': ?idToken,
              'access_token': ?accessToken,
              'oauth_token_secret': ?credential.secret,
              'nonce': ?credential.rawNonce,
            },
          ).query,
        });
        // These errors come with HTTP 200, to carry the credential.
        final email = response['email'] as String?;
        if (response['errorMessage'] case final String message) {
          throw authError(message, email: email, credential: credential);
        }
        if (response['needConfirmation'] == true) {
          throw FirebaseAuthException(
            code: 'account-exists-with-different-credential',
            message:
                'An account with the same email already exists, with other '
                'sign-in credentials.',
            email: email,
            credential: credential,
          );
        }
        return response;
      default:
        throw UnimplementedError(
          'firebase_auth_desktop_rest does not support this credential of '
          '${credential.providerId}.',
        );
    }
  }

  /// The code in [link], which can be wrapped in other links.
  static String _codeOf(String link) {
    Map<String, String> parameters;
    try {
      parameters = Uri.parse(link).queryParameters;
    } on FormatException {
      parameters = const {};
    }
    if (parameters['oobCode'] case final code?) return code;
    final wrapped = parameters['link'] ?? parameters['deep_link_id'];
    if (wrapped != null) return _codeOf(wrapped);
    throw localError('invalid-action-code', 'The link has no sign-in code.');
  }

  // The public interface.

  @override
  UserPlatform? get currentUser => _currentUser;

  @override
  Stream<UserPlatform?> authStateChanges() =>
      _usersOf((change) => change.ofUser);

  @override
  Stream<UserPlatform?> idTokenChanges() =>
      _usersOf((change) => change.ofToken);

  @override
  Stream<UserPlatform?> userChanges() => _usersOf((_) => true);

  /// The current user, then the one after every change that [test] accepts.
  Stream<UserPlatform?> _usersOf(bool Function(_Change) test) => Stream.multi((
    listener,
  ) {
    listener.add(_currentUser);
    final subscription = _changes.stream
        .where(test)
        .listen((change) => listener.add(change.user), onDone: listener.close);
    listener.onCancel = subscription.cancel;
  });

  @override
  String? get languageCode => _api.languageCode;

  @override
  Future<void> setLanguageCode(String? languageCode) async =>
      _api.languageCode = languageCode;

  @override
  Future<void> useAuthEmulator(String host, int port) async {
    _api.emulator = (host: host, port: port);
    _restore();
  }

  /// The settings are for features that are not here, and for iOS.
  @override
  Future<void> setSettings({
    bool appVerificationDisabledForTesting = false,
    String? userAccessGroup,
    bool migrateCurrentUser = false,
    String? phoneNumber,
    String? smsCode,
    bool? forceRecaptchaFlow,
  }) async {}

  /// With [Persistence.NONE] and [Persistence.SESSION] the session is not
  /// written on the disk, and ends with the app.
  @override
  Future<void> setPersistence(Persistence persistence) async {
    _persistent = switch (persistence) {
      Persistence.LOCAL || Persistence.INDEXED_DB => true,
      Persistence.NONE || Persistence.SESSION => false,
    };
    _save();
  }

  @override
  Future<UserCredentialPlatform> signInAnonymously() async {
    if (_currentUser?.isAnonymous ?? false) {
      return _credential(const {}, isNewUser: false);
    }
    return await _open(
      await _call('signUp', {'returnSecureToken': true}),
      isNewUser: true,
    );
  }

  @override
  Future<UserCredentialPlatform> createUserWithEmailAndPassword(
    String email,
    String password,
  ) async => await _open(
    await _call('signUp', {
      'email': email,
      'password': password,
      'returnSecureToken': true,
    }),
    providerId: 'password',
    isNewUser: true,
  );

  @override
  Future<UserCredentialPlatform> signInWithEmailAndPassword(
    String email,
    String password,
  ) => signInWithCredential(
    EmailAuthProvider.credential(email: email, password: password),
  );

  @override
  Future<UserCredentialPlatform> signInWithEmailLink(
    String email,
    String emailLink,
  ) => signInWithCredential(
    EmailAuthProvider.credentialWithLink(email: email, emailLink: emailLink),
  );

  @override
  Future<UserCredentialPlatform> signInWithCredential(
    AuthCredential credential,
  ) async => await _open(
    await _exchange(credential, tenantId: tenantId),
    providerId: credential.providerId,
  );

  @override
  Future<UserCredentialPlatform> signInWithCustomToken(String token) async =>
      await _open(
        await _call('signInWithCustomToken', {
          'token': token,
          'returnSecureToken': true,
        }),
      );

  @override
  Future<void> signOut() async => _close(_session);

  @override
  Future<void> sendPasswordResetEmail(
    String email, [
    ActionCodeSettings? actionCodeSettings,
  ]) => _call('sendOobCode', {
    ..._settings(actionCodeSettings),
    'requestType': 'PASSWORD_RESET',
    'email': email,
  });

  @override
  Future<void> sendSignInLinkToEmail(
    String email,
    ActionCodeSettings actionCodeSettings,
  ) => _call('sendOobCode', {
    ..._settings(actionCodeSettings),
    'requestType': 'EMAIL_SIGNIN',
    'email': email,
  });

  static Map<String, Object?> _settings(ActionCodeSettings? settings) =>
      settings == null
      ? const {}
      : {
          'continueUrl': settings.url,
          'canHandleCodeInApp': settings.handleCodeInApp,
          'linkDomain': settings.linkDomain,
          'iOSBundleId': settings.iOSBundleId,
          if (settings.androidPackageName case final package?) ...{
            'androidPackageName': package,
            'androidInstallApp': settings.androidInstallApp,
            'androidMinimumVersion': settings.androidMinimumVersion,
          },
        };

  @override
  Future<void> applyActionCode(String code) =>
      _call('update', {'oobCode': code});

  @override
  Future<ActionCodeInfo> checkActionCode(String code) async {
    final response = await _call('resetPassword', {'oobCode': code});
    final operation = switch (response['requestType']) {
      'PASSWORD_RESET' => ActionCodeInfoOperation.passwordReset,
      'VERIFY_EMAIL' => ActionCodeInfoOperation.verifyEmail,
      'RECOVER_EMAIL' => ActionCodeInfoOperation.recoverEmail,
      'EMAIL_SIGNIN' => ActionCodeInfoOperation.emailSignIn,
      'VERIFY_AND_CHANGE_EMAIL' => ActionCodeInfoOperation.verifyAndChangeEmail,
      'REVERT_SECOND_FACTOR_ADDITION' =>
        ActionCodeInfoOperation.revertSecondFactorAddition,
      _ => ActionCodeInfoOperation.unknown,
    };
    final email = response['email'] as String?;
    final newEmail = response['newEmail'] as String?;
    final changes = operation == ActionCodeInfoOperation.verifyAndChangeEmail;
    return ActionCodeInfo(
      operation: operation,
      data: ActionCodeInfoData(
        email: changes ? newEmail : email,
        previousEmail: changes ? email : newEmail,
      ),
    );
  }

  @override
  Future<String> verifyPasswordResetCode(String code) async {
    final info = await checkActionCode(code);
    final email = info.data['email'];
    if (info.operation != ActionCodeInfoOperation.passwordReset ||
        email is! String) {
      throw localError(
        'invalid-action-code',
        'The code is not for the reset of a password.',
      );
    }
    return email;
  }

  @override
  Future<void> confirmPasswordReset(String code, String newPassword) =>
      _call('resetPassword', {'oobCode': code, 'newPassword': newPassword});
}

class _RestUserCredential extends UserCredentialPlatform {
  _RestUserCredential({
    required super.auth,
    super.user,
    super.credential,
    super.additionalUserInfo,
  });
}
