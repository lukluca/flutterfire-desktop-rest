import 'dart:convert';

import 'package:firebase_auth_desktop_rest/src/auth_errors.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';

/// The tokens of a signed-in user and what the server last said of the account.
class Session {
  Session._(this.uid, this._refreshToken, this._idToken, this._expiresAt);

  /// The session that [response], of a sign-in, opens. Its [account] is still
  /// to be read.
  factory Session.of(Map<String, Object?> response) {
    if (response case {
      'idToken': final String idToken,
      'refreshToken': final String refreshToken,
    }) {
      return Session._(
        _uidOf(idToken),
        refreshToken,
        idToken,
        _expiration(response['expiresIn'], idToken),
      );
    }
    throw localError('internal-error', 'The server sent no tokens.');
  }

  /// Reads what [toJson] wrote, `null` if it is not a session.
  static Session? fromJson(Object? json) => switch (json) {
    {
      'uid': final String uid,
      'refreshToken': final String refreshToken,
      'idToken': final String idToken,
      'expiresAt': final int expiresAt,
      'account': final Map<String, Object?> account,
    } =>
      Session._(
        uid,
        refreshToken,
        idToken,
        DateTime.fromMillisecondsSinceEpoch(expiresAt),
      ).._account = _fieldsInUse(account),
    _ => null,
  };

  /// The ID of the user.
  final String uid;

  String _refreshToken;
  String _idToken;
  DateTime _expiresAt;

  /// The refresh in progress, shared by those who need its result.
  Future<void>? refreshing;

  final _changes = <Future<void>>{};

  /// Counts [change], a request that may revoke the tokens and bring new ones,
  /// among those that [changesDone] waits for.
  Future<T> during<T>(Future<T> change) {
    late final Future<void> done;
    void end() => _changes.remove(done);
    done = change.then((_) => end(), onError: (_) => end());
    _changes.add(done);
    return change;
  }

  /// Completes, never with an error, when the changes now in progress end.
  Future<void> get changesDone => Future.wait(_changes);

  Map<String, Object?> _account = const {};

  /// The account, as `accounts:lookup` describes it. Only the fields in use
  /// are kept.
  Map<String, Object?> get account => _account;

  /// The number of the lookup that [account] comes from, 0 if it was read from
  /// the disk.
  int _lookup = 0;

  /// Takes [account], the answer of the lookup number [lookup], unless the
  /// answer of one sent later is already here.
  void takeAccount(Map<String, Object?> account, {required int lookup}) {
    if (lookup < _lookup) return;
    _lookup = lookup;
    _account = _fieldsInUse(account);
  }

  static Map<String, Object?> _fieldsInUse(Map<String, Object?> account) => {
    for (final field in const [
      'email',
      'emailVerified',
      'displayName',
      'photoUrl',
      'phoneNumber',
      'tenantId',
      'createdAt',
      'lastLoginAt',
      'providerUserInfo',
      'mfaInfo',
    ])
      field: ?account[field],
  };

  /// The token to refresh the session with.
  String get refreshToken => _refreshToken;

  /// The last ID token.
  String get idToken => _idToken;

  /// How long the server makes an ID token last.
  static const _tokenLife = Duration(hours: 1);

  /// How long before its end an ID token is replaced.
  static const _margin = Duration(minutes: 5);

  /// Whether the ID token is too close to its end to be used, or its end is
  /// further away than a token can last: the clock was put back since the token
  /// arrived, and there is no telling how old it is.
  ///
  /// The `exp` claim would not do: it is in the time of the server, and a clock
  /// that is always wrong would make every token look expired, or none.
  bool get isExpiring {
    final left = _expiresAt.difference(DateTime.now());
    // A clock put back by less than the margin does no harm.
    return left < _margin || left > _tokenLife + _margin;
  }

  /// The tenant of the user, `null` outside of the multi-tenant projects.
  String? get tenantId => _account['tenantId'] as String?;

  /// The providers linked to the account.
  Iterable<Map<String, Object?>> get providers =>
      (_account['providerUserInfo'] as List<Object?>? ?? const [])
          .whereType<Map<String, Object?>>();

  /// Whether [providerId] is linked to the account.
  bool isLinkedTo(String providerId) =>
      providers.any((provider) => provider['providerId'] == providerId);

  /// Takes the tokens of [response], if it carries any; says whether it did.
  bool takeTokens(Map<String, Object?> response) {
    // The two APIs spell them differently.
    final idToken = response['idToken'] ?? response['id_token'];
    final refreshToken = response['refreshToken'] ?? response['refresh_token'];
    if (idToken is! String || refreshToken is! String) return false;
    _idToken = idToken;
    _refreshToken = refreshToken;
    _expiresAt = _expiration(
      response['expiresIn'] ?? response['expires_in'],
      idToken,
    );
    return true;
  }

  /// Becomes [other], a newer session of the same user.
  void adopt(Session other) {
    _idToken = other._idToken;
    _refreshToken = other._refreshToken;
    _expiresAt = other._expiresAt;
    takeAccount(other._account, lookup: other._lookup);
  }

  /// What [Session.fromJson] reads.
  Map<String, Object?> toJson() => {
    'uid': uid,
    'refreshToken': _refreshToken,
    'idToken': _idToken,
    'expiresAt': _expiresAt.millisecondsSinceEpoch,
    'account': _account,
  };

  /// The ID token with its claims.
  InternalIdTokenResult describeToken() {
    final claims = claimsOf(_idToken);
    final firebase = claims['firebase'];
    final details = firebase is Map<String, Object?>
        ? firebase
        : const <String, Object?>{};
    int? milliseconds(String claim) => switch (claims[claim]) {
      final num seconds => (seconds * 1000).round(),
      _ => null,
    };
    return InternalIdTokenResult(
      token: _idToken,
      expirationTimestamp: milliseconds('exp'),
      authTimestamp: milliseconds('auth_time'),
      issuedAtTimestamp: milliseconds('iat'),
      signInProvider: details['sign_in_provider'] as String?,
      signInSecondFactor: details['sign_in_second_factor'] as String?,
      claims: claims,
    );
  }

  /// The account in the form of the platform interface.
  InternalUserDetails describeUser() {
    final email = _account['email'] as String?;
    final verified = _account['emailVerified'] == true;
    final anonymous =
        email == null &&
        providers.isEmpty &&
        describeToken().signInProvider == 'anonymous';
    return InternalUserDetails(
      userInfo: InternalUserInfo(
        uid: uid,
        email: email,
        displayName: _account['displayName'] as String?,
        photoUrl: _account['photoUrl'] as String?,
        phoneNumber: _account['phoneNumber'] as String?,
        isAnonymous: anonymous,
        isEmailVerified: verified,
        tenantId: tenantId,
        // As on the other native platforms: `User.toString` prints it.
        refreshToken: '',
        creationTimestamp: _timestamp('createdAt'),
        lastSignInTimestamp: _timestamp('lastLoginAt'),
      ),
      providerData: [
        for (final provider in providers)
          {
            'providerId': provider['providerId'],
            'uid': provider['rawId'] ?? '',
            'email': provider['email'],
            'displayName': provider['displayName'],
            'photoUrl': provider['photoUrl'],
            'phoneNumber': provider['phoneNumber'],
            'isAnonymous': false,
            'isEmailVerified': verified,
          },
      ],
    );
  }

  int? _timestamp(String field) => int.tryParse('${_account[field]}');

  /// The end of [idToken], which lasts [seconds]. The answers about the second
  /// factors do not tell them: then they come from the token itself.
  static DateTime _expiration(Object? seconds, String idToken) {
    var life = int.tryParse('$seconds');
    if (life == null) {
      if (claimsOf(idToken) case {'iat': final int from, 'exp': final int to}) {
        life = to - from;
      }
    }
    return DateTime.now().add(Duration(seconds: life ?? 0));
  }

  static String _uidOf(String idToken) => switch (claimsOf(idToken)['sub']) {
    final String uid => uid,
    _ => throw localError('internal-error', 'The ID token has no user.'),
  };
}

/// The claims of [idToken]. Its signature is not verified: it comes from the
/// server, and it is up to who receives it to check it.
Map<String, Object?> claimsOf(String idToken) {
  try {
    final payload = base64Url.normalize(idToken.split('.')[1]);
    return jsonDecode(utf8.decode(base64Url.decode(payload)))
        as Map<String, Object?>;
  } on Object {
    throw localError('internal-error', 'The ID token cannot be read.');
  }
}
