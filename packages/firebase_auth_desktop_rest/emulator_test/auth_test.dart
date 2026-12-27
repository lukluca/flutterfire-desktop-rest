// The real protocol, against the Auth emulator. Run it with
// `tool/emulator-tests.sh`.
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_desktop_rest/firebase_auth_desktop_rest.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    show ActionCodeInfoOperation, FirebaseAuthPlatform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_desktop_rest/firebase_core_desktop_rest.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../test/fake_keyring.dart';

const _project = 'demo-desktop-rest';
const _password = 'secret-1';

var _emailCount = 0;

/// An address that no other test, or earlier run, has used.
String _newEmail() =>
    'user-${DateTime.now().microsecondsSinceEpoch}-${_emailCount++}'
    '@example.com';

/// The code of the last email that the emulator "sent" to [email].
Future<({String code, String link})> _lastEmailTo(String email) async {
  final response = await http.get(
    Uri.parse('http://127.0.0.1:9399/emulator/v1/projects/$_project/oobCodes'),
  );
  final codes = (jsonDecode(response.body) as Map)['oobCodes'] as List;
  final last = codes.cast<Map<String, Object?>>().lastWhere(
    (code) => code['email'] == email || code['newEmail'] == email,
  );
  return (code: last['oobCode']! as String, link: last['oobLink']! as String);
}

/// Gives an SMS second factor to the user of [idToken].
Future<void> _enrollSms(String? idToken) async {
  const server = 'http://127.0.0.1:9399';
  Future<Map<String, Object?>> enrollment(
    String step,
    Map<String, Object?> body,
  ) async {
    final response = await http.post(
      Uri.parse(
        '$server/identitytoolkit.googleapis.com/v2/accounts/'
        'mfaEnrollment:$step?key=demo',
      ),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({...body, 'idToken': idToken}),
    );
    expect(response.statusCode, 200, reason: response.body);
    return jsonDecode(response.body) as Map<String, Object?>;
  }

  final started = await enrollment('start', {
    'phoneEnrollmentInfo': {'phoneNumber': '+15555550100'},
  });
  final session = (started['phoneSessionInfo']! as Map)['sessionInfo'];
  final sent = await http.get(
    Uri.parse('$server/emulator/v1/projects/$_project/verificationCodes'),
  );
  final codes = (jsonDecode(sent.body) as Map)['verificationCodes'] as List;
  final code = codes.cast<Map<String, Object?>>().lastWhere(
    (code) => code['sessionInfo'] == session,
  )['code'];
  await enrollment('finalize', {
    'displayName': 'SMS',
    'phoneVerificationInfo': {'sessionInfo': session, 'code': code},
  });
}

Matcher _failsWith(String code) =>
    throwsA(isA<FirebaseAuthException>().having((e) => e.code, 'code', code));

OAuthCredential _google(String id, String email) =>
    GoogleAuthProvider.credential(
      idToken: jsonEncode({'sub': id, 'email': email, 'email_verified': true}),
    );

void main() {
  late FirebaseAuth auth;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final sessions = Directory.systemTemp.createTempSync('auth_test');
    addTearDown(() => sessions.deleteSync(recursive: true));
    FirebaseCoreRest.registerWith();
    FirebaseAuthPlatform.instance = FirebaseAuthRest(
      sessions: sessions,
      keyring: FakeKeyring(),
    );
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: 'demo',
        appId: 'demo',
        messagingSenderId: '0',
        projectId: _project,
      ),
    );
    auth = FirebaseAuth.instance;
    await auth.useAuthEmulator('127.0.0.1', 9399);
  });

  setUp(() => auth.signOut());

  Future<User> register(String email) async =>
      (await auth.createUserWithEmailAndPassword(
        email: email,
        password: _password,
      )).user!;

  test('an account is created, signed in to and deleted', () async {
    final email = _newEmail();
    final uid = (await register(email)).uid;
    await auth.signOut();

    final credential = await auth.signInWithEmailAndPassword(
      email: email,
      password: _password,
    );
    expect(credential.user!.uid, uid);
    expect(credential.user!.metadata.creationTime, isNotNull);

    await credential.user!.delete();
    expect(auth.currentUser, isNull);
    await expectLater(
      auth.signInWithEmailAndPassword(email: email, password: _password),
      throwsA(isA<FirebaseAuthException>()),
    );
  });

  test('the errors have the codes of the official plugin', () async {
    final email = _newEmail();
    await register(email);

    await expectLater(register(email), _failsWith('email-already-in-use'));
    await expectLater(
      auth.createUserWithEmailAndPassword(email: _newEmail(), password: 'x'),
      _failsWith('weak-password'),
    );
    await expectLater(register('nothing'), _failsWith('invalid-email'));
  });

  test('an anonymous user becomes a permanent one', () async {
    final anonymous = (await auth.signInAnonymously()).user!;
    expect(anonymous.isAnonymous, isTrue);

    final email = _newEmail();
    final linked = await anonymous.linkWithCredential(
      EmailAuthProvider.credential(email: email, password: _password),
    );

    expect(linked.user!.uid, anonymous.uid);
    expect(linked.user!.isAnonymous, isFalse);
    expect(linked.user!.email, email);
  });

  test('the ID token is refreshed', () async {
    final user = (await auth.signInAnonymously()).user!;

    final token = await user.getIdToken(true);
    final result = await user.getIdTokenResult();

    expect(token, isNotEmpty);
    expect(result.claims!['sub'], user.uid);
    expect(result.signInProvider, 'anonymous');
  });

  test('the profile and the password are changed', () async {
    final email = _newEmail();
    final user = await register(email);

    await user.updateProfile(
      displayName: 'Ada',
      photoURL: 'https://example.com/a.png',
    );
    expect(auth.currentUser!.displayName, 'Ada');
    await user.updatePhotoURL(null);
    expect(auth.currentUser!.displayName, 'Ada');
    expect(auth.currentUser!.photoURL, isNull);

    await user.updatePassword('secret-2');
    await user.getIdToken(true);
    await user.reauthenticateWithCredential(
      EmailAuthProvider.credential(email: email, password: 'secret-2'),
    );
  });

  test('a second factor is listed, required and removed', () async {
    final email = _newEmail();
    final user = await register(email);
    await user.sendEmailVerification();
    await auth.applyActionCode((await _lastEmailTo(email)).code);
    await user.getIdToken(true);
    // The emulator has only SMS, which the package cannot enroll.
    await _enrollSms(await user.getIdToken());
    await user.reload();

    final factor = (await user.multiFactor.getEnrolledFactors()).single;
    expect(factor, isA<PhoneMultiFactorInfo>());
    expect(factor.displayName, 'SMS');
    expect(factor.enrollmentTimestamp, greaterThan(0));
    await expectLater(
      auth.signInWithEmailAndPassword(email: email, password: _password),
      throwsA(
        isA<FirebaseAuthException>()
            .having((e) => e.code, 'code', 'second-factor-required')
            .having(
              (e) => e,
              'type',
              isNot(isA<FirebaseAuthMultiFactorException>()),
            ),
      ),
    );

    await user.multiFactor.unenroll(multiFactorInfo: factor);

    expect(await user.multiFactor.getEnrolledFactors(), isEmpty);
    await auth.signInWithEmailAndPassword(email: email, password: _password);
  });

  test('a change of password keeps the requests in progress', () async {
    final user = await register(_newEmail());
    // The emulator revokes the tokens of the seconds before.
    await Future<void>.delayed(const Duration(milliseconds: 1100));

    await Future.wait([
      user.updatePassword('secret-2'),
      user.reload(),
      user.getIdToken(true),
    ]);

    expect(auth.currentUser?.uid, user.uid);
    await user.reload();
  });

  test('a custom token opens a session', () async {
    // The emulator accepts tokens that are not signed.
    String part(Object json) =>
        base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    const audience =
        'https://identitytoolkit.googleapis.com/'
        'google.identity.identitytoolkit.v1.IdentityToolkit';
    final uid = 'custom-${DateTime.now().microsecondsSinceEpoch}';
    final token =
        '${part({'alg': 'none', 'typ': 'JWT'})}.'
        '${part({
          'aud': audience,
          'uid': uid,
          'claims': {'role': 'admin'},
        })}.';

    final user = (await auth.signInWithCustomToken(token)).user!;

    expect(user.uid, uid);
    expect(user.isAnonymous, isFalse);
    expect((await user.getIdTokenResult()).claims!['role'], 'admin');
  });

  test('a provider signs in, is linked and unlinked', () async {
    final email = _newEmail();
    final google = _google('google-$email', email);
    final first = await auth.signInWithCredential(google);
    expect(first.additionalUserInfo!.isNewUser, isTrue);
    expect(first.user!.providerData.single.providerId, 'google.com');
    await first.user!.reauthenticateWithCredential(google);

    final other = await register(_newEmail());
    await expectLater(
      other.linkWithCredential(google),
      _failsWith('credential-already-in-use'),
    );
    final linked = await other.linkWithCredential(
      _google('other-$email', _newEmail()),
    );
    expect(linked.user!.providerData, hasLength(2));
    final unlinked = await linked.user!.unlink('google.com');
    expect(unlinked.providerData.single.providerId, 'password');
  });

  test('an email link signs in', () async {
    final email = _newEmail();
    await auth.sendSignInLinkToEmail(
      email: email,
      actionCodeSettings: ActionCodeSettings(
        url: 'http://localhost/finish',
        handleCodeInApp: true,
      ),
    );
    final link = (await _lastEmailTo(email)).link;
    expect(auth.isSignInWithEmailLink(link), isTrue);

    final result = await auth.signInWithEmailLink(
      email: email,
      emailLink: link,
    );

    expect(result.user!.email, email);
    expect(result.user!.emailVerified, isTrue);
  });

  test('the address is verified, then changed', () async {
    final email = _newEmail();
    final user = await register(email);
    await user.sendEmailVerification();
    await auth.applyActionCode((await _lastEmailTo(email)).code);
    await user.reload();
    expect(auth.currentUser!.emailVerified, isTrue);

    final newEmail = _newEmail();
    await user.verifyBeforeUpdateEmail(newEmail);
    final code = (await _lastEmailTo(newEmail)).code;
    final info = await auth.checkActionCode(code);
    expect(info.operation, ActionCodeInfoOperation.verifyAndChangeEmail);
    expect(info.data, {'email': newEmail, 'previousEmail': email});
  });

  test('a forgotten password is reset', () async {
    final email = _newEmail();
    await register(email);
    await auth.sendPasswordResetEmail(email: email);
    final code = (await _lastEmailTo(email)).code;

    expect(await auth.verifyPasswordResetCode(code), email);
    await auth.confirmPasswordReset(code: code, newPassword: 'secret-3');

    await auth.signInWithEmailAndPassword(email: email, password: 'secret-3');
    await expectLater(
      auth.confirmPasswordReset(code: code, newPassword: 'secret-4'),
      _failsWith('invalid-action-code'),
    );
  });
}
