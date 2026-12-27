part of 'firebase_auth_rest.dart';

/// The second factors in [enrollments], as the server describes them. Those of
/// a kind that the plugin does not know are left out.
List<MultiFactorInfo> _factorsOf(Object? enrollments) => [
  if (enrollments is List<Object?>)
    for (final enrollment in enrollments)
      if (enrollment case {'mfaEnrollmentId': final String uid})
        if (enrollment.containsKey('totpInfo'))
          TotpMultiFactorInfo(
            factorId: 'totp',
            uid: uid,
            displayName: enrollment['displayName'] as String?,
            enrollmentTimestamp: _secondsOf(enrollment['enrolledAt']),
          )
        else if (enrollment['phoneInfo'] case final String phoneNumber)
          PhoneMultiFactorInfo(
            factorId: 'phone',
            uid: uid,
            displayName: enrollment['displayName'] as String?,
            enrollmentTimestamp: _secondsOf(enrollment['enrolledAt']),
            phoneNumber: phoneNumber,
          ),
];

double _secondsOf(Object? time) =>
    (DateTime.tryParse('$time')?.millisecondsSinceEpoch ?? 0) / 1000;

/// The second factors of a [_RestUser]. Only TOTP ones can be enrolled.
class _RestMultiFactor extends MultiFactorPlatform {
  _RestMultiFactor(this._restAuth, this._session) : super(_restAuth);

  final FirebaseAuthRest _restAuth;
  final Session _session;

  _RestUser get _user => _RestUser(_restAuth, _session);

  @override
  Future<MultiFactorSession> getSession() async {
    _user._current;
    return _EnrollmentSession(this);
  }

  @override
  Future<List<MultiFactorInfo>> getEnrolledFactors() async =>
      _factorsOf(_user._current.account['mfaInfo']);

  Future<TotpSecretPlatform> _generateSecret() async {
    final response = await _restAuth._callAs(
      _user._current,
      'mfaEnrollment:start',
      {'totpEnrollmentInfo': const <String, Object?>{}},
    );
    if (response case {
      'totpSessionInfo':
          {
            'sharedSecretKey': final String secretKey,
            'sessionInfo': final String sessionInfo,
          } &&
          final Map<String, Object?> info,
    }) {
      return _RestTotpSecret(
        info,
        secretKey,
        sessionInfo: sessionInfo,
        defaultAccountName: _session.account['email'] as String?,
        defaultIssuer: _restAuth.app.name,
      );
    }
    throw localError('internal-error', 'The server sent no TOTP secret.');
  }

  @override
  Future<void> enroll(
    MultiFactorAssertionPlatform assertion, {
    String? displayName,
  }) async {
    if (assertion is! _EnrollmentAssertion) throw _unsupported(assertion);
    final user = _user;
    await user._take(
      await _restAuth._callAs(user._current, 'mfaEnrollment:finalize', {
        'displayName': displayName,
        'totpVerificationInfo': {
          'sessionInfo': assertion.sessionInfo,
          'verificationCode': assertion.code,
        },
      }),
    );
  }

  @override
  Future<void> unenroll({
    String? factorUid,
    MultiFactorInfo? multiFactorInfo,
  }) async {
    final uid = factorUid ?? multiFactorInfo?.uid;
    if (uid == null) {
      throw ArgumentError('Either factorUid or multiFactorInfo is needed');
    }
    final user = _user;
    await user._take(
      await _restAuth._callAs(user._current, 'mfaEnrollment:withdraw', {
        'mfaEnrollmentId': uid,
      }),
    );
  }
}

/// The enrollment of a second factor by a user. The ID token is not kept here:
/// it is read when needed, because it can expire in the meantime.
class _EnrollmentSession extends MultiFactorSession {
  _EnrollmentSession(this.multiFactor) : super('enrollment');

  final _RestMultiFactor multiFactor;
}

/// A sign-in that waits for the second factor.
class _RestMultiFactorResolver extends MultiFactorResolverPlatform {
  _RestMultiFactorResolver(
    List<MultiFactorInfo> hints, {
    required this.finalize,
  }) : super(hints, MultiFactorSession('sign-in'));

  final Future<UserCredentialPlatform> Function(_SignInAssertion) finalize;

  @override
  Future<UserCredentialPlatform> resolveSignIn(
    MultiFactorAssertionPlatform assertion,
  ) async => assertion is _SignInAssertion
      ? await finalize(assertion)
      : throw _unsupported(assertion);
}

Error _unsupported(MultiFactorAssertionPlatform assertion) =>
    assertion is _EnrollmentAssertion || assertion is _SignInAssertion
    ? ArgumentError(
        'An assertion for the enrollment cannot be used for the sign-in, or '
        'the other way round',
      )
    : UnimplementedError(
        'firebase_auth_desktop_rest supports only TOTP as a second factor.',
      );

/// The [code] that proves that the secret of [sessionInfo] is in an app.
class _EnrollmentAssertion extends MultiFactorAssertionPlatform {
  _EnrollmentAssertion(this.sessionInfo, this.code);

  final String sessionInfo;
  final String code;
}

/// The [code] of the factor [enrollmentId].
class _SignInAssertion extends MultiFactorAssertionPlatform {
  _SignInAssertion(this.enrollmentId, this.code);

  final String enrollmentId;
  final String code;
}

class _RestTotpMultiFactorGenerator extends TotpMultiFactorGeneratorPlatform {
  @override
  Future<TotpSecretPlatform> generateSecret(MultiFactorSession session) async =>
      session is _EnrollmentSession
      ? await session.multiFactor._generateSecret()
      : throw ArgumentError('The session must come from getSession()');

  @override
  Future<MultiFactorAssertionPlatform> getAssertionForEnrollment(
    TotpSecretPlatform secret,
    String oneTimePassword,
  ) async => secret is _RestTotpSecret
      ? _EnrollmentAssertion(secret.sessionInfo, oneTimePassword)
      : throw ArgumentError('The secret must come from generateSecret()');

  @override
  Future<MultiFactorAssertionPlatform> getAssertionForSignIn(
    String enrollmentId,
    String oneTimePassword,
  ) async => _SignInAssertion(enrollmentId, oneTimePassword);
}

class _RestTotpSecret extends TotpSecretPlatform {
  _RestTotpSecret(
    Map<String, Object?> info,
    String secretKey, {
    required this.sessionInfo,
    required this.defaultAccountName,
    required this.defaultIssuer,
  }) : super(
         info['periodSec'] as int?,
         info['verificationCodeLength'] as int?,
         DateTime.tryParse('${info['finalizeEnrollmentTime']}')?.toLocal(),
         info['hashingAlgorithm'] as String?,
         secretKey,
       );

  /// Identifies the enrollment for the server.
  final String sessionInfo;

  final String? defaultAccountName;
  final String defaultIssuer;

  /// As described in
  /// https://github.com/google/google-authenticator/wiki/Key-Uri-Format.
  @override
  Future<String> generateQrCodeUrl({
    String? accountName,
    String? issuer,
  }) async {
    String encoded(String? value, String byDefault) =>
        Uri.encodeComponent(value == null || value.isEmpty ? byDefault : value);
    final account = encoded(accountName, defaultAccountName ?? 'unknownuser');
    final by = encoded(issuer, defaultIssuer);
    return [
      'otpauth://totp/$by:$account?secret=$secretKey&issuer=$by',
      if (hashingAlgorithm != null) 'algorithm=$hashingAlgorithm',
      if (codeLength != null) 'digits=$codeLength',
      if (codeIntervalSeconds != null) 'period=$codeIntervalSeconds',
    ].join('&');
  }

  @override
  Future<void> openInOtpApp(String qrCodeUrl) => openOtpUrl(qrCodeUrl);
}
