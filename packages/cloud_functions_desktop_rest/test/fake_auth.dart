import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuth;
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';

/// The `idTokenSource` the README gives to apps that use `firebase_auth`.
Future<String?> firebaseAuthIdToken(FirebaseApp app) async =>
    await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();

/// What `FirebaseAuth` talks to in the tests, in place of the native plugin:
/// a session whose ID token is given by the test.
class FakeAuthPlatform extends FirebaseAuthPlatform {
  FakeAuthPlatform();

  /// Installs a fresh one with nobody signed in.
  factory FakeAuthPlatform.install() {
    final auth = FakeAuthPlatform();
    FirebaseAuthPlatform.instance = auth;
    return auth;
  }

  /// The apps a session was asked for.
  final List<String> askedFor = [];

  @override
  UserPlatform? currentUser;

  /// Signs a user in; [idToken] is asked at every read of the token.
  void signIn(Future<String?> Function() idToken) =>
      currentUser = _FakeUser(this, idToken);

  @override
  FirebaseAuthPlatform delegateFor({required FirebaseApp app}) {
    askedFor.add(app.name);
    return this;
  }

  @override
  FirebaseAuthPlatform setInitialValues({
    InternalUserDetails? currentUser,
    String? languageCode,
  }) => this;
}

class _FakeUser extends UserPlatform {
  _FakeUser(FirebaseAuthPlatform auth, this._idToken)
    : super(
        auth,
        _NoMultiFactor(auth),
        InternalUserDetails(
          userInfo: InternalUserInfo(
            uid: 'uid',
            isAnonymous: false,
            isEmailVerified: true,
          ),
          providerData: [],
        ),
      );

  final Future<String?> Function() _idToken;

  @override
  Future<String?> getIdToken(bool forceRefresh) => _idToken();
}

class _NoMultiFactor extends MultiFactorPlatform {
  _NoMultiFactor(super.auth);
}
