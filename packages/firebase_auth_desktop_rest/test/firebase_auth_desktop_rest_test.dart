import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_desktop_rest/firebase_auth_desktop_rest.dart';
import 'package:firebase_auth_desktop_rest/src/auth_api.dart';
import 'package:firebase_auth_desktop_rest/src/keyring.dart';
import 'package:firebase_auth_desktop_rest/src/otp_app.dart';
import 'package:firebase_auth_desktop_rest/src/session.dart';
import 'package:firebase_auth_desktop_rest/src/session_store.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    show ActionCodeInfoOperation, FirebaseAuthPlatform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_desktop_rest/firebase_core_desktop_rest.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    show FirebasePlatform;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_keyring.dart';

var _appCount = 0;

String _jwt(String uid, {String provider = 'password', int serial = 0}) {
  String part(Object json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final claims = {
    'sub': uid,
    'iat': 1000,
    'exp': 4600,
    'auth_time': 900,
    'role': 'admin',
    'serial': serial,
    'firebase': {'sign_in_provider': provider},
  };
  return '${part({'alg': 'none'})}.${part(claims)}.';
}

Map<String, Object?> _tokens(
  String uid, {
  String provider = 'password',
  int serial = 0,
  int expiresIn = 3600,
}) => {
  'idToken': _jwt(uid, provider: provider, serial: serial),
  'refreshToken': 'refresh-$uid-$serial',
  'expiresIn': '$expiresIn',
};

Map<String, Object?> _error(String message) => {
  'error': {'code': 400, 'message': message},
};

/// A file that is there and cannot be deleted. Permissions would not do: they
/// do not stop root, who may be running the tests.
class _UndeletableFile extends Fake implements File {
  @override
  bool existsSync() => true;

  @override
  void deleteSync({bool recursive = false}) =>
      throw const FileSystemException('Read-only file system');
}

/// What a file system without permissions, such as FAT, says of a directory.
class _OpenToAll extends Fake implements FileStat {
  @override
  int get mode => 0x1ff;
}

void main() {
  late Directory sessions;
  late FakeKeyring keyring;
  late List<http.Request> requests;
  late Map<String, Object?> account;

  /// The answers by the last part of the path; an `error` is an HTTP 400, and
  /// a future is a slow answer.
  late Map<String, FutureOr<Object?> Function(Map<String, Object?> body)>
  answers;
  late FirebaseApp app;
  late FirebaseAuth auth;

  Future<http.Response> respond(http.Request request) async {
    requests.add(request);
    final method = request.url.path.split(RegExp('[:/]')).last;
    final body = method == 'token'
        ? request.bodyFields
        : jsonDecode(request.body) as Map<String, Object?>;
    final answer = await answers[method]!(body);
    if (answer is Exception) throw answer;
    final failed = answer is Map && answer.containsKey('error');
    return http.Response.bytes(
      utf8.encode(answer is String ? answer : jsonEncode(answer)),
      failed ? 400 : 200,
    );
  }

  void register({http.Client? client}) {
    FirebaseAuthRest.registerWith();
    FirebaseAuthPlatform.instance = FirebaseAuthRest(
      client: client ?? MockClient(respond),
      sessions: sessions,
      keyring: keyring,
    );
  }

  /// The app after a restart: only what is on the disk, and in the keyring, is
  /// left.
  Future<FirebaseAuth> restart() async {
    await app.delete();
    register();
    app = await Firebase.initializeApp(name: app.name, options: app.options);
    return auth = FirebaseAuth.instanceFor(app: app);
  }

  Map<String, Object?> bodyOf(String method) {
    final request = requests.lastWhere((r) => r.url.path.endsWith(method));
    return jsonDecode(request.body) as Map<String, Object?>;
  }

  int count(String method) =>
      requests.where((r) => r.url.path.endsWith(method)).length;

  Future<FirebaseAuthException> failureOf(Future<Object?> call) async {
    try {
      await call;
    } on FirebaseAuthException catch (error) {
      return error;
    }
    fail('The call did not fail.');
  }

  Future<User> signIn() async => (await auth.signInWithEmailAndPassword(
    email: 'ada@example.com',
    password: 'secret',
  )).user!;

  /// Runs [body] and returns what it printed with `debugPrint`.
  Future<List<String?>> printedBy(Future<void> Function() body) async {
    final printed = <String?>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add(message);
    try {
      await body();
    } finally {
      debugPrint = original;
    }
    return printed;
  }

  /// Makes the next lookup read the account now, but answer only when the
  /// result is completed.
  Completer<void> delayNextLookup() {
    final arrival = Completer<void>();
    final lookup = answers['lookup']!;
    answers['lookup'] = (_) {
      answers['lookup'] = lookup;
      final answer = {
        'users': [
          {...account},
        ],
      };
      return arrival.future.then((_) => answer);
    };
    return arrival;
  }

  Iterable<File> files() =>
      sessions.existsSync() ? sessions.listSync().whereType<File>() : const [];

  /// What is stored, as another process would read it.
  Future<Map<String, Object?>> stored() async {
    final store = SessionStore(directory: sessions, keyring: keyring);
    return (await store.read('key:${app.name}'))!.toJson();
  }

  File fileOf(String extension) => File(
    '${sessions.path}/${Uri.encodeComponent('key:${app.name}')}$extension',
  );

  /// Leaves the session of Ada as version 0.1.0 did, in clear text.
  void leavePlainFile() {
    sessions.createSync();
    final session = Session.of(_tokens('ada'))..takeAccount(account, lookup: 1);
    fileOf('.json').writeAsStringSync(jsonEncode(session.toJson()));
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final temporary = Directory.systemTemp.createTempSync('auth_test');
    addTearDown(() => temporary.deleteSync(recursive: true));
    sessions = Directory('${temporary.path}/sessions');
    keyring = FakeKeyring();
    requests = [];
    account = {
      'localId': 'ada',
      'email': 'ada@example.com',
      'emailVerified': true,
      'displayName': 'Ada',
      'passwordHash': 'hash',
      'createdAt': '1000',
      'lastLoginAt': '2000',
      'providerUserInfo': [
        {
          'providerId': 'password',
          'rawId': 'ada@example.com',
          'email': 'ada@example.com',
        },
      ],
    };
    answers = {
      'signInWithPassword': (_) => _tokens('ada'),
      'lookup': (_) => {
        'users': [account],
      },
    };
    FirebaseCoreRest.registerWith();
    register();
    Firebase.delegatePackingProperty = FirebasePlatform.instance;
    app = await Firebase.initializeApp(
      name: 'app-${_appCount++}',
      options: const FirebaseOptions(
        apiKey: 'key',
        appId: 'app',
        messagingSenderId: '0',
        projectId: 'demo-project',
      ),
    );
    auth = FirebaseAuth.instanceFor(app: app);
  });

  group('sign in', () {
    test('with a password gives the user and its profile', () async {
      final credential = await auth.signInWithEmailAndPassword(
        email: 'ada@example.com',
        password: 'secret',
      );

      final request = requests.first;
      expect(
        request.url.toString(),
        'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword'
        '?key=key',
      );
      expect(bodyOf('signInWithPassword'), {
        'email': 'ada@example.com',
        'password': 'secret',
        'returnSecureToken': true,
      });
      expect(credential.additionalUserInfo!.isNewUser, isFalse);
      final user = auth.currentUser!;
      expect(user.uid, 'ada');
      expect(user.displayName, 'Ada');
      expect(user.emailVerified, isTrue);
      expect(user.isAnonymous, isFalse);
      expect(user.metadata.creationTime!.millisecondsSinceEpoch, 1000);
      expect(user.providerData.single.providerId, 'password');
      expect(user.toString(), isNot(contains('refresh-ada')));
    });

    test('with a new email and password creates the user', () async {
      answers['signUp'] = (_) => _tokens('ada');

      final credential = await auth.createUserWithEmailAndPassword(
        email: 'ada@example.com',
        password: 'secret',
      );

      expect(bodyOf('signUp'), {
        'email': 'ada@example.com',
        'password': 'secret',
        'returnSecureToken': true,
      });
      expect(credential.additionalUserInfo!.isNewUser, isTrue);
      expect(credential.additionalUserInfo!.providerId, 'password');
      expect(credential.user!.uid, 'ada');
      expect(auth.currentUser!.email, 'ada@example.com');
    });

    test('with a custom token says whether the user is new', () async {
      for (final isNewUser in [true, false]) {
        answers['signInWithCustomToken'] = (_) => {
          ..._tokens('ada', provider: 'custom'),
          'isNewUser': isNewUser,
        };

        final credential = await auth.signInWithCustomToken('custom-token');

        expect(bodyOf('signInWithCustomToken'), {
          'token': 'custom-token',
          'returnSecureToken': true,
        });
        expect(credential.additionalUserInfo!.isNewUser, isNewUser);
        expect(auth.currentUser!.uid, 'ada');
      }
    });

    test('again as the same user keeps the User objects valid', () async {
      final before = await signIn();
      final users = <User?>[];
      final subscription = auth.authStateChanges().listen(users.add);
      addTearDown(subscription.cancel);
      answers['signInWithPassword'] = (_) => _tokens('ada', serial: 1);
      account['displayName'] = 'Countess';

      await signIn();
      await pumpEventQueue();

      expect(auth.currentUser!.displayName, 'Countess');
      expect(await before.getIdToken(), _jwt('ada', serial: 1));
      await before.reload();
      expect((await stored())['refreshToken'], 'refresh-ada-1');
      // Only the user at the time of the subscription: nobody else signed in.
      expect(users, hasLength(1));
    });

    test('as somebody else makes the User objects invalid', () async {
      final before = await signIn();
      answers['signInWithPassword'] = (_) => _tokens('bob');
      account = {'localId': 'bob'};

      await signIn();

      expect(auth.currentUser!.uid, 'bob');
      expect((await failureOf(before.getIdToken())).code, 'no-current-user');
    });

    test('anonymously twice keeps the same user', () async {
      account = {'localId': 'anon'};
      answers['signUp'] = (_) => _tokens('anon', provider: 'anonymous');

      final first = await auth.signInAnonymously();
      final second = await auth.signInAnonymously();

      expect(first.user!.isAnonymous, isTrue);
      expect(first.additionalUserInfo!.isNewUser, isTrue);
      expect(second.additionalUserInfo!.isNewUser, isFalse);
      expect(second.user!.uid, 'anon');
      expect(count('signUp'), 1);
    });

    test(
      'with an email link sends the code, also from a wrapped link',
      () async {
        answers['signInWithEmailLink'] = (_) => _tokens('ada');
        final link = Uri.https('app.example.com', '/', {
          'link': 'https://x.example.com/?mode=signIn&oobCode=the%2Bcode',
        });

        await auth.signInWithEmailLink(
          email: 'ada@example.com',
          emailLink: '$link',
        );

        expect(bodyOf('signInWithEmailLink')['oobCode'], 'the+code');
      },
    );

    test('with the tokens of a provider returns its profile', () async {
      answers['signInWithIdp'] = (_) => {
        ..._tokens('ada', provider: 'google.com'),
        'providerId': 'google.com',
        'oauthIdToken': 'google-token',
        'isNewUser': true,
        'rawUserInfo': '{"locale":"it"}',
      };

      final credential = await auth.signInWithCredential(
        GoogleAuthProvider.credential(idToken: 'a&b', accessToken: 'c'),
      );

      final postBody = bodyOf('signInWithIdp')['postBody']! as String;
      expect(Uri.splitQueryString(postBody), {
        'providerId': 'google.com',
        'id_token': 'a&b',
        'access_token': 'c',
      });
      expect(credential.additionalUserInfo!.isNewUser, isTrue);
      expect(credential.additionalUserInfo!.profile, {'locale': 'it'});
      expect(
        (credential.credential! as OAuthCredential).idToken,
        'google-token',
      );
    });

    test(
      'an email of another provider is refused with the credential',
      () async {
        answers['signInWithIdp'] = (_) => {
          'needConfirmation': true,
          'email': 'ada@example.com',
        };
        final google = GoogleAuthProvider.credential(idToken: 'token');

        final error = await failureOf(auth.signInWithCredential(google));

        expect(error.code, 'account-exists-with-different-credential');
        expect(error.email, 'ada@example.com');
        expect(error.credential, google);
        expect(auth.currentUser, isNull);
      },
    );

    test('with a phone number is not implemented', () {
      expect(
        auth.signInWithCredential(
          PhoneAuthProvider.credential(verificationId: 'x', smsCode: '1'),
        ),
        throwsUnimplementedError,
      );
    });

    test('the tenant and the language are sent', () async {
      auth.tenantId = 'tenant';
      await auth.setLanguageCode('it');

      await signIn();

      expect(bodyOf('signInWithPassword')['tenantId'], 'tenant');
      expect(requests.first.headers['X-Firebase-Locale'], 'it');
    });
  });

  group('errors', () {
    for (final (message, code) in [
      ('INVALID_LOGIN_CREDENTIALS', 'invalid-credential'),
      ('EMAIL_NOT_FOUND', 'user-not-found'),
      ('USER_DISABLED', 'user-disabled'),
      ('TOO_MANY_ATTEMPTS_TRY_LATER : Wait.', 'too-many-requests'),
      ('INVALID_EMAIL', 'invalid-email'),
      ('API key not valid. Please pass a valid API key.', 'invalid-api-key'),
      ('Requests from referer <empty> are blocked.', 'app-not-authorized'),
      ('Something else', 'internal-error'),
    ]) {
      test('$message is $code', () async {
        answers['signInWithPassword'] = (_) => _error(message);

        expect((await failureOf(signIn())).code, code);
      });
    }

    test('the explanation of the server is the message', () async {
      answers['signUp'] = (_) => _error('WEAK_PASSWORD : Too short');

      final error = await failureOf(
        auth.createUserWithEmailAndPassword(email: 'a@b.c', password: 'x'),
      );

      expect(error.code, 'weak-password');
      expect(error.message, 'Too short');
    });

    test('no network is network-request-failed', () async {
      answers['signInWithPassword'] = (_) => const SocketException('down');

      expect((await failureOf(signIn())).code, 'network-request-failed');
    });

    test('no answer in time is network-request-failed, and the request is '
        'aborted', () {
      fakeAsync((async) {
        var aborted = false;
        register(
          client: MockClient.streaming((request, _) {
            unawaited(
              (request as http.Abortable).abortTrigger!.then(
                (_) => aborted = true,
              ),
            );
            return Completer<http.StreamedResponse>().future;
          }),
        );
        FirebaseAuthException? error;
        unawaited(failureOf(signIn()).then((failure) => error = failure));

        async.elapse(AuthApi.timeout - const Duration(seconds: 1));
        expect(error, isNull);
        expect(aborted, isFalse);

        async.elapse(const Duration(seconds: 1));
        expect(error!.code, 'network-request-failed');
        expect(aborted, isTrue);
      });
    });

    test('an answer that is not JSON is internal-error', () async {
      answers['signInWithPassword'] = (_) => '<html>';

      expect((await failureOf(signIn())).code, 'internal-error');
    });
  });

  group('ID token', () {
    test('is reused until it is about to expire', () async {
      final user = await signIn();

      expect(await user.getIdToken(), _jwt('ada'));
      expect(count('token'), 0);
    });

    test('is refreshed once for calls made together', () async {
      answers['signInWithPassword'] = (_) => _tokens('ada', expiresIn: 60);
      var serial = 0;
      answers['token'] = (body) {
        serial++;
        return {
          'id_token': _jwt('ada', serial: serial),
          'refresh_token': 'next',
          'expires_in': '3600',
        };
      };
      final user = await signIn();
      final before = count('token');

      final tokens = await Future.wait([
        user.getIdToken(true),
        user.getIdToken(true),
      ]);

      expect(count('token'), before + 1);
      expect(tokens.toSet(), {_jwt('ada', serial: serial)});
      expect(requests.last.url.host, 'securetoken.googleapis.com');
    });

    for (final (moved, refreshes) in [
      (const Duration(days: 300), 1),
      (const Duration(minutes: 6), 1),
      // Within the margin that is left before the end of the token.
      (const Duration(minutes: 4), 0),
    ]) {
      test(
        'a clock put back by ${moved.inMinutes} min after the token was saved '
        'makes $refreshes refresh(es)',
        () async {
          await signIn();
          final saved = await stored();
          final expiresAt = saved['expiresAt']! as int;
          saved['expiresAt'] = expiresAt + moved.inMilliseconds;
          await SessionStore(
            directory: sessions,
            keyring: keyring,
          ).write('key:${app.name}', Session.fromJson(saved)!);
          answers['token'] = (_) => {
            'id_token': _jwt('ada', serial: 1),
            'refresh_token': 'next',
            'expires_in': '3600',
          };
          await restart();

          final token = await auth.currentUser!.getIdToken();
          await auth.currentUser!.getIdToken();

          expect(token, _jwt('ada', serial: refreshes));
          // The new expiration is right: the token is not refreshed again.
          expect(count('token'), refreshes);
        },
      );
    }

    test('has its claims and times', () async {
      final result = await (await signIn()).getIdTokenResult();

      expect(result.claims!['role'], 'admin');
      expect(result.signInProvider, 'password');
      expect(result.expirationTime!.millisecondsSinceEpoch, 4600000);
    });

    for (final message in [
      'TOKEN_EXPIRED',
      'USER_NOT_FOUND',
      'USER_DISABLED',
      'INVALID_REFRESH_TOKEN',
    ]) {
      test('$message ends the session', () async {
        final user = await signIn();
        answers['token'] = (_) => _error(message);

        await failureOf(user.getIdToken(true));

        expect(auth.currentUser, isNull);
        expect(files(), isEmpty);
      });
    }

    test('without network the session stays', () async {
      final user = await signIn();
      answers['token'] = (_) => const SocketException('down');

      final error = await failureOf(user.getIdToken(true));

      expect(error.code, 'network-request-failed');
      expect(auth.currentUser, isNotNull);
    });
  });

  group('a request that fails after a change of password', () {
    late User user;
    late Completer<Object?> lateAnswer;

    setUp(() async {
      user = await signIn();
      lateAnswer = Completer();
      answers['update'] = (_) => _tokens('ada', serial: 1);
    });

    /// Has the lookups with the old token answered by [lateAnswer], the ones
    /// with the new token by [current].
    void holdLookup({Object? Function()? current}) =>
        answers['lookup'] = (body) => body['idToken'] == _jwt('ada')
        ? lateAnswer.future
        : current?.call() ??
              {
                'users': [account],
              };

    test('a refresh gives the new token', () async {
      answers['token'] = (_) => lateAnswer.future;

      final token = user.getIdToken(true);
      await user.updatePassword('secret2');
      lateAnswer.complete(_error('TOKEN_EXPIRED'));

      expect(await token, _jwt('ada', serial: 1));
      expect(auth.currentUser, isNotNull);
      expect((await restart()).currentUser, isNotNull);
    });

    test('a reload is repeated with the new token', () async {
      holdLookup();

      final reload = user.reload();
      await user.updatePassword('secret2');
      account['displayName'] = 'Ada L.';
      lateAnswer.complete(_error('TOKEN_EXPIRED'));
      await reload;

      expect(bodyOf('lookup')['idToken'], _jwt('ada', serial: 1));
      expect(auth.currentUser!.displayName, 'Ada L.');
      expect((await restart()).currentUser, isNotNull);
    });

    test('a change to the account is repeated with the new token', () async {
      answers['update'] = (body) =>
          body.containsKey('displayName') && body['idToken'] == _jwt('ada')
          ? lateAnswer.future
          : _tokens('ada', serial: 1);

      final update = user.updateDisplayName('Ada L.');
      await user.updatePassword('secret2');
      lateAnswer.complete(_error('TOKEN_EXPIRED'));
      await update;

      expect(bodyOf('update')['displayName'], 'Ada L.');
      expect(bodyOf('update')['idToken'], _jwt('ada', serial: 1));
      expect(auth.currentUser, isNotNull);
    });

    test('ends the session if the new token is refused too', () async {
      var disabled = false;
      holdLookup(current: () => disabled ? _error('USER_DISABLED') : null);

      final reload = failureOf(user.reload());
      await user.updatePassword('secret2');
      disabled = true;
      lateAnswer.complete(_error('TOKEN_EXPIRED'));

      expect((await reload).code, 'user-disabled');
      expect(auth.currentUser, isNull);
      expect(files(), isEmpty);
    });

    test('is not repeated after a sign-out', () async {
      holdLookup();

      final reload = failureOf(user.reload());
      await user.updatePassword('secret2');
      await auth.signOut();
      final before = requests.length;
      lateAnswer.complete(_error('TOKEN_EXPIRED'));

      expect((await reload).code, 'user-token-expired');
      expect(requests.length, before);
      expect(auth.currentUser, isNull);
    });
  });

  group('a request that fails before the answer to a change of password', () {
    late User user;
    late Completer<Object?> change;

    setUp(() async {
      user = await signIn();
      change = Completer();
      answers['update'] = (_) => change.future;
      answers['token'] = (_) => _error('TOKEN_EXPIRED');
      answers['lookup'] = (body) => body['idToken'] == _jwt('ada')
          ? _error('TOKEN_EXPIRED')
          : {
              'users': [account],
            };
    });

    test('waits for the new tokens', () async {
      final update = user.updatePassword('secret2');
      final reload = user.reload();
      final token = user.getIdToken(true);
      await pumpEventQueue();
      expect(auth.currentUser, isNotNull);
      change.complete(_tokens('ada', serial: 1));
      await Future.wait([update, reload]);

      expect(await token, _jwt('ada', serial: 1));
      expect(auth.currentUser, isNotNull);
      expect((await restart()).currentUser, isNotNull);
    });

    test('waits for the new tokens of a password that is linked', () async {
      account['providerUserInfo'] = <Object?>[];
      final lookup = answers['lookup']!;
      answers['lookup'] = (_) => {
        'users': [account],
      };
      answers['signUp'] = (_) => change.future;

      final link = user.linkWithCredential(
        EmailAuthProvider.credential(email: 'ada@example.com', password: 'x'),
      );
      await pumpEventQueue();
      expect(count('signUp'), 1);
      answers['lookup'] = lookup;
      final reload = user.reload();
      await pumpEventQueue();
      change.complete(_tokens('ada', serial: 1));
      await Future.wait([link, reload]);

      expect(auth.currentUser, isNotNull);
    });

    test('ends the session if the change fails', () async {
      final update = failureOf(user.updatePassword('secret2'));
      final reload = failureOf(user.reload());
      await pumpEventQueue();
      change.complete(const SocketException('down'));

      expect((await update).code, 'network-request-failed');
      expect((await reload).code, 'user-token-expired');
      expect(auth.currentUser, isNull);
      expect(files(), isEmpty);
    });

    test('two changes that are both refused do not wait forever', () async {
      final updates = [
        failureOf(user.updatePassword('secret2')),
        failureOf(user.updateDisplayName('Ada L.')),
      ];
      await pumpEventQueue();
      change.complete(_error('TOKEN_EXPIRED'));

      for (final error in await Future.wait(updates)) {
        expect(error.code, 'user-token-expired');
      }
      expect(auth.currentUser, isNull);
    });
  });

  test('a reload refused without new tokens ends the session', () async {
    // The token is refreshed by the reload itself, and is still refused.
    answers['signInWithPassword'] = (_) => _tokens('ada', expiresIn: 60);
    var serial = 0;
    answers['token'] = (_) => {
      'id_token': _jwt('ada', serial: ++serial),
      'refresh_token': 'refresh-$serial',
      'expires_in': '3600',
    };
    final user = await signIn();
    // As after an hour: the next request refreshes the token.
    answers['update'] = (_) => _tokens('ada', serial: 9, expiresIn: 60);
    answers['lookup'] = (_) => const SocketException('down');
    await failureOf(user.updatePassword('secret2'));
    answers['lookup'] = (_) => _error('TOKEN_EXPIRED');
    final before = (count('token'), count('lookup'));

    expect((await failureOf(user.reload())).code, 'user-token-expired');

    expect((count('token'), count('lookup')), (before.$1, before.$2 + 1));
    expect(auth.currentUser, isNull);
    expect(files(), isEmpty);
  });

  group('streams', () {
    test('each reports its own changes, after the current user', () async {
      final log = <String>[];
      void listen(String name, Stream<User?> stream) {
        final subscription = stream.listen(
          (user) => log.add('$name ${user?.displayName}'),
        );
        addTearDown(subscription.cancel);
      }

      listen('auth', auth.authStateChanges());
      listen('token', auth.idTokenChanges());
      listen('user', auth.userChanges());
      await pumpEventQueue();
      expect(log, ['auth null', 'token null', 'user null']);

      log.clear();
      final user = await signIn();
      await pumpEventQueue();
      expect(log, ['auth Ada', 'token Ada', 'user Ada']);

      log.clear();
      account['displayName'] = 'Countess';
      await user.reload();
      await pumpEventQueue();
      expect(log, ['user Countess']);

      log.clear();
      answers['token'] = (_) => {
        'id_token': _jwt('ada', serial: 1),
        'refresh_token': 'next',
        'expires_in': '3600',
      };
      await user.getIdToken(true);
      await pumpEventQueue();
      expect(log, ['token Countess', 'user Countess']);

      log.clear();
      await auth.signOut();
      await pumpEventQueue();
      expect(log, ['auth null', 'token null', 'user null']);
    });
  });

  group('persistence', () {
    test('the user is there right after a restart', () async {
      await signIn();

      await restart();

      expect(auth.currentUser!.uid, 'ada');
      expect(auth.currentUser!.displayName, 'Ada');
      expect(await auth.currentUser!.getIdToken(), _jwt('ada'));
      expect((await auth.authStateChanges().first)!.uid, 'ada');
    });

    test('only the user of the system can open the sessions', () async {
      await signIn();

      expect(sessions.statSync().mode & 0x3f, 0);
      expect(files(), hasLength(1));
      expect(jsonEncode(await stored()), isNot(contains('hash')));
    });

    test('signing out deletes the session', () async {
      await signIn();
      await auth.signOut();

      expect(files(), isEmpty);
      await restart();
      expect(auth.currentUser, isNull);
    });

    test('Persistence.NONE writes nothing', () async {
      await signIn();
      await auth.setPersistence(Persistence.NONE);

      expect(files(), isEmpty);
      expect(auth.currentUser, isNotNull);
    });

    const wrongType =
        '{"uid":"a","refreshToken":"r","idToken":"x","expiresAt":1,'
        '"account":{"email":1}}';
    for (final content in [
      '{',
      '[]',
      '{"uid":"a","refreshToken":"r","idToken":"x","expiresAt":1,"account":{}}',
      wrongType,
    ]) {
      test('a damaged file is nobody signed in: $content', () async {
        await signIn();
        files().single.writeAsStringSync(content);
        await restart();
        expect(auth.currentUser, isNull);

        files().single.deleteSync();
        fileOf('.json').writeAsStringSync(content);
        await restart();
        expect(auth.currentUser, isNull);
        expect(files(), isEmpty);
      });
    }

    test(
      'a disk that cannot be written does not prevent the sign-in',
      () async {
        sessions.parent.createSync();
        File(sessions.path).writeAsStringSync('in the way');

        expect((await signIn()).uid, 'ada');
      },
    );

    test(
      'a file that cannot be deleted does not prevent the sign-out',
      () async {
        final user = await signIn();

        final printed = await printedBy(
          () => IOOverrides.runZoned(
            auth.signOut,
            createFile: (_) => _UndeletableFile(),
          ),
        );

        expect(printed.single, contains('could not be deleted'));
        expect(auth.currentUser, isNull);
        expect((await failureOf(user.getIdToken())).code, 'no-current-user');
      },
    );

    test('nothing is written in a directory that stays open to the other '
        'users', () async {
      final printed = await printedBy(
        () => IOOverrides.runZoned(signIn, statSync: (_) => _OpenToAll()),
      );

      expect(printed.single, contains('Other users can read it'));
      expect(auth.currentUser!.uid, 'ada');
      expect(sessions.existsSync(), isTrue);
      expect(sessions.listSync(), isEmpty);
    });

    test('the emulator has its own sessions', () async {
      await signIn();

      await auth.useAuthEmulator('127.0.0.1', 9399);
      expect(auth.currentUser, isNull);
      await signIn();

      expect(
        requests.last.url.toString(),
        'http://127.0.0.1:9399/identitytoolkit.googleapis.com/v1/'
        'accounts:lookup?key=key',
      );
      expect(files(), hasLength(2));
    });

    test('what is stored is encrypted', () async {
      await signIn();

      final bytes = files().single.readAsBytesSync();
      final text = latin1.decode(bytes);
      expect(text, isNot(contains('refresh-ada')));
      expect(text, isNot(contains('ada@example.com')));

      // One altered bit is enough to refuse it.
      bytes.last ^= 1;
      files().single.writeAsBytesSync(bytes);
      await restart();
      expect(auth.currentUser, isNull);
    });

    test('the keyring is not asked until there is a session', () async {
      await restart();
      await auth.signOut();
      await auth.setPersistence(Persistence.NONE);
      await signIn();
      expect(keyring.requests, 0);

      await auth.setPersistence(Persistence.LOCAL);
      await auth.currentUser!.reload();
      expect(keyring.requests, 1);
    });

    test('a file in clear text is encrypted and deleted', () async {
      leavePlainFile();

      await restart();

      expect(auth.currentUser!.uid, 'ada');
      expect(files().single.path, fileOf('.session').path);
      await restart();
      expect(auth.currentUser!.uid, 'ada');
    });

    test('an app that was there before the registration gets its user '
        'later', () async {
      await signIn();
      FirebaseCoreRest.initializers.clear();
      await app.delete();
      app = await Firebase.initializeApp(name: app.name, options: app.options);
      auth = FirebaseAuth.instanceFor(app: app);

      expect((await auth.authStateChanges().first)!.uid, 'ada');
      expect(auth.currentUser!.uid, 'ada');
    });

    test('a sign-out while the session is being read wins', () async {
      await signIn();
      await auth.useAuthEmulator('127.0.0.1', 9399);
      await signIn();
      final users = <User?>[];
      final subscription = auth.authStateChanges().listen(users.add);
      addTearDown(subscription.cancel);
      await pumpEventQueue();

      final switched = auth.useAuthEmulator('127.0.0.1', 9399);
      await auth.signOut();
      await switched;
      await pumpEventQueue();

      expect(auth.currentUser, isNull);
      expect(users.last, isNull);
      expect(files(), hasLength(1));
    });

    group('without a keyring', () {
      setUp(() => keyring.failure = const KeyringException('locked'));

      test('the session ends with the app', () async {
        expect((await signIn()).uid, 'ada');
        expect(files(), isEmpty);

        await restart();
        expect(auth.currentUser, isNull);
      });

      test('a file in clear text is used once and deleted', () async {
        leavePlainFile();

        await restart();

        expect(auth.currentUser!.uid, 'ada');
        expect(files(), isEmpty);
      });

      test('clear text is written only if the app allows it, until there is a '
          'keyring', () async {
        FirebaseAuthRest.allowUnencryptedSession = true;
        addTearDown(() => FirebaseAuthRest.allowUnencryptedSession = false);

        await signIn();
        expect(fileOf('.json').readAsStringSync(), contains('refresh-ada'));
        await restart();
        expect(auth.currentUser!.uid, 'ada');

        keyring.failure = null;
        await restart();
        expect(auth.currentUser!.uid, 'ada');
        expect(files().single.path, fileOf('.session').path);
      });
    });

    group('when the keyring gets locked', () {
      setUp(() async {
        await signIn();
        keyring.failure = const KeyringException('locked');
        await restart();
      });

      test('the session waits for it to be unlocked', () async {
        expect(auth.currentUser, isNull);
        await auth.setPersistence(Persistence.LOCAL);

        keyring.failure = null;
        await restart();

        expect(auth.currentUser!.uid, 'ada');
      });

      test('a sign-out deletes the session all the same', () async {
        await auth.signOut();

        expect(files(), isEmpty);
      });

      test('the session of somebody else does not leave the old one', () async {
        answers['signInWithPassword'] = (_) => _tokens('bob');
        await signIn();

        expect(auth.currentUser!.uid, 'bob');
        expect(files(), isEmpty);
      });
    });

    test('a write that waits for the keyring does not bring back a session '
        'that was deleted', () async {
      final answer = keyring.delay = Completer();
      final signingIn = signIn();
      await pumpEventQueue();
      expect(auth.currentUser!.uid, 'ada');

      await auth.signOut();
      answer.complete();
      await signingIn;

      expect(keyring.requests, 1);
      expect(auth.currentUser, isNull);
      expect(files(), isEmpty);
    });

    test('a keyring that does not answer blocks nothing for long', () async {
      await signIn();
      await app.delete();
      register();
      keyring.delay = Completer();
      final options = app.options;

      fakeAsync((async) {
        var initialized = false;
        unawaited(
          Firebase.initializeApp(name: app.name, options: options).then((_) {
            initialized = true;
          }),
        );
        async.elapse(SessionStore.timeout);
        expect(initialized, isTrue);
      });

      auth = FirebaseAuth.instanceFor(app: app);
      expect(auth.currentUser, isNull);
      expect(files(), hasLength(1));
    });

    test('follows the XDG directories', () {
      String? path(Map<String, String> environment) =>
          SessionStore.defaultDirectory(environment, '/opt/app/my_app')?.path;

      const folder = 'firebase_auth_desktop_rest/my_app';
      expect(path({'XDG_DATA_HOME': '/data', 'HOME': '/h'}), '/data/$folder');
      expect(path({'HOME': '/h'}), '/h/.local/share/$folder');
      expect(
        path({'XDG_DATA_HOME': 'relative', 'HOME': '/h'}),
        '/h/.local/share/$folder',
      );
      expect(path({}), isNull);
    });
  });

  group('user', () {
    test('the profile is changed and what is null is deleted', () async {
      final user = await signIn();
      answers['update'] = (_) {
        account['displayName'] = 'Countess';
        return <String, Object?>{};
      };

      await user.updateProfile(displayName: 'Countess', photoURL: null);

      expect(bodyOf('update'), {
        'displayName': 'Countess',
        'deleteAttribute': ['PHOTO_URL'],
        'returnSecureToken': true,
        'idToken': _jwt('ada'),
      });
      expect(auth.currentUser!.displayName, 'Countess');
    });

    group('an older answer does not replace a newer one:', () {
      late User user;

      setUp(() async {
        user = await signIn();
        answers['update'] = (body) {
          account['displayName'] = body['displayName'];
          return <String, Object?>{};
        };
      });

      Future<void> expectCountess() async {
        expect(auth.currentUser!.displayName, 'Countess');
        expect(jsonEncode(await stored()), contains('Countess'));
      }

      test('a slow reload and a change of the profile', () async {
        final arrival = delayNextLookup();
        final reload = user.reload();
        await pumpEventQueue();

        await user.updateDisplayName('Countess');
        await expectCountess();
        arrival.complete();
        await reload;

        await expectCountess();
        account['displayName'] = 'Lovelace';
        await user.reload();
        expect(auth.currentUser!.displayName, 'Lovelace');
      });

      test('a slow reload and a new sign-in of the same user', () async {
        final arrival = delayNextLookup();
        final reload = user.reload();
        await pumpEventQueue();

        account['displayName'] = 'Countess';
        await signIn();
        await expectCountess();
        arrival.complete();
        await reload;

        await expectCountess();
      });

      test('a slow sign-in and a change of the profile', () async {
        answers['signInWithPassword'] = (_) => _tokens('ada', serial: 1);
        final arrival = delayNextLookup();
        final again = signIn();
        await pumpEventQueue();

        await user.updateDisplayName('Countess');
        arrival.complete();
        await again;

        await expectCountess();
        expect(await user.getIdToken(), _jwt('ada', serial: 1));
      });
    });

    test('the tokens after a change of password replace the old ones, even if '
        'the account cannot be read again', () async {
      final user = await signIn();
      answers['update'] = (_) => _tokens('ada', serial: 1);
      answers['lookup'] = (_) => const SocketException('down');

      await failureOf(user.updatePassword('new'));

      expect(await user.getIdToken(), _jwt('ada', serial: 1));
      expect((await stored())['refreshToken'], 'refresh-ada-1');
    });

    test('a password is linked to an anonymous user', () async {
      final linked = account;
      account = {'localId': 'ada'};
      answers['signUp'] = (_) => _tokens('ada', provider: 'anonymous');
      final user = (await auth.signInAnonymously()).user!;
      answers['signUp'] = (_) {
        account = linked;
        return _tokens('ada', serial: 1);
      };

      final result = await user.linkWithCredential(
        EmailAuthProvider.credential(email: 'ada@example.com', password: 'x'),
      );

      expect(bodyOf('signUp')['idToken'], _jwt('ada', provider: 'anonymous'));
      expect(result.user!.isAnonymous, isFalse);
      expect(result.user!.email, 'ada@example.com');
    });

    test('linking twice and unlinking what is not there are refused', () async {
      final user = await signIn();

      final linked = await failureOf(
        user.linkWithCredential(
          EmailAuthProvider.credential(email: 'a', password: 'b'),
        ),
      );
      final unlinked = await failureOf(user.unlink('google.com'));

      expect(linked.code, 'provider-already-linked');
      expect(unlinked.code, 'no-such-provider');
    });

    test('a provider is unlinked', () async {
      (account['providerUserInfo']! as List).add({'providerId': 'google.com'});
      final user = await signIn();
      answers['update'] = (_) {
        (account['providerUserInfo']! as List).removeLast();
        return <String, Object?>{};
      };

      final after = await user.unlink('google.com');

      expect(bodyOf('update'), {
        'deleteProvider': ['google.com'],
        'returnSecureToken': true,
        'idToken': _jwt('ada'),
      });
      expect(after.providerData.single.providerId, 'password');
      expect(auth.currentUser!.providerData.single.providerId, 'password');
      // Without new tokens in the answer, the old ones are still good.
      expect(await user.getIdToken(), _jwt('ada'));
    });

    test('a credential of another account is refused, with its data', () async {
      final user = await signIn();
      answers['signInWithIdp'] = (_) => {
        'errorMessage': 'FEDERATED_USER_ID_ALREADY_LINKED',
        'email': 'ada@example.com',
      };

      final error = await failureOf(
        user.linkWithCredential(GoogleAuthProvider.credential(idToken: 't')),
      );

      expect(error.code, 'credential-already-in-use');
      expect(error.credential, isNotNull);
    });

    test('reauthentication replaces the tokens', () async {
      final user = await signIn();
      answers['signInWithPassword'] = (_) => _tokens('ada', serial: 1);

      final result = await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(
          email: 'ada@example.com',
          password: 'secret',
        ),
      );

      expect(result.user!.uid, 'ada');
      expect(result.additionalUserInfo!.isNewUser, isFalse);
      expect(await user.getIdToken(), _jwt('ada', serial: 1));
      expect((await stored())['refreshToken'], 'refresh-ada-1');
    });

    test('reauthentication as somebody else is a mismatch', () async {
      final user = await signIn();
      final credential = EmailAuthProvider.credential(
        email: 'bob@example.com',
        password: 'x',
      );

      answers['signInWithPassword'] = (_) => _tokens('bob');
      final other = await failureOf(
        user.reauthenticateWithCredential(credential),
      );
      answers['signInWithPassword'] = (_) => _error('EMAIL_NOT_FOUND');
      final nobody = await failureOf(
        user.reauthenticateWithCredential(credential),
      );

      expect(other.code, 'user-mismatch');
      expect(nobody.code, 'user-mismatch');
      expect(auth.currentUser!.uid, 'ada');
      expect(await user.getIdToken(), _jwt('ada'));
    });

    test('deleting it signs out', () async {
      final user = await signIn();
      answers['delete'] = (_) => <String, Object?>{};

      await user.delete();

      expect(auth.currentUser, isNull);
      expect((await failureOf(user.reload())).code, 'no-current-user');
    });

    test('a request that ends after the sign-out does not bring the user '
        'back', () async {
      final user = await signIn();

      final reload = user.reload();
      await auth.signOut();
      await reload;

      expect(auth.currentUser, isNull);
      expect(files(), isEmpty);
    });
  });

  group('second factor', () {
    const totp = {
      'mfaEnrollmentId': 'totp-1',
      'displayName': 'Phone app',
      'enrolledAt': '2026-12-25T10:00:00.500Z',
      'totpInfo': <String, Object?>{},
    };
    const sms = {
      'mfaEnrollmentId': 'sms-1',
      'phoneInfo': '+*******1234',
      'enrolledAt': '2026-12-25T10:00:00Z',
    };

    /// The answers about the second factors do not have `expiresIn`.
    Map<String, Object?> tokens(String uid, {int serial = 1}) =>
        _tokens(uid, serial: serial)..remove('expiresIn');

    Map<String, Object?> pending(List<Object?> factors) => {
      'localId': 'ada',
      'email': 'ada@example.com',
      'mfaPendingCredential': 'pending',
      'mfaInfo': factors,
    };

    Future<FirebaseAuthMultiFactorException> challengeOf(
      Future<Object?> call,
    ) async => await failureOf(call) as FirebaseAuthMultiFactorException;

    Future<TotpSecret> newSecret(User user) async {
      answers['start'] = (_) => {
        'totpSessionInfo': {
          'sharedSecretKey': 'SECRET',
          'verificationCodeLength': 6,
          'hashingAlgorithm': 'SHA1',
          'periodSec': 30,
          'sessionInfo': 'session',
          'finalizeEnrollmentTime': '2026-12-25T10:05:00Z',
        },
      };
      return await TotpMultiFactorGenerator.generateSecret(
        await user.multiFactor.getSession(),
      );
    }

    test('a secret is generated, with its QR code', () async {
      final secret = await newSecret(await signIn());

      expect(
        requests.last.url.toString(),
        'https://identitytoolkit.googleapis.com/v2/accounts/'
        'mfaEnrollment:start?key=key',
      );
      expect(bodyOf('mfaEnrollment:start'), {
        'idToken': _jwt('ada'),
        'totpEnrollmentInfo': <String, Object?>{},
      });
      expect(secret.secretKey, 'SECRET');
      expect(secret.codeLength, 6);
      expect(secret.codeIntervalSeconds, 30);
      expect(secret.hashingAlgorithm, 'SHA1');
      expect(
        secret.enrollmentCompletionDeadline!.toUtc(),
        DateTime.utc(2026, 12, 25, 10, 5),
      );
      const end = '&algorithm=SHA1&digits=6&period=30';
      expect(
        await secret.generateQrCodeUrl(
          accountName: 'Ada & C',
          issuer: 'My:App',
        ),
        'otpauth://totp/My%3AApp:Ada%20%26%20C?secret=SECRET'
        '&issuer=My%3AApp$end',
      );
      expect(
        await secret.generateQrCodeUrl(),
        'otpauth://totp/${app.name}:ada%40example.com?secret=SECRET'
        '&issuer=${app.name}$end',
      );
    });

    test('is enrolled and unenrolled, and the new tokens are taken', () async {
      final user = await signIn();
      final secret = await newSecret(user);
      answers['finalize'] = (_) {
        account['mfaInfo'] = [totp];
        return tokens('ada');
      };
      expect(await user.multiFactor.getEnrolledFactors(), isEmpty);

      await user.multiFactor.enroll(
        await TotpMultiFactorGenerator.getAssertionForEnrollment(
          secret,
          '123456',
        ),
        displayName: 'Phone app',
      );

      expect(bodyOf('mfaEnrollment:finalize'), {
        'idToken': _jwt('ada'),
        'displayName': 'Phone app',
        'totpVerificationInfo': {
          'sessionInfo': 'session',
          'verificationCode': '123456',
        },
      });
      expect(await user.getIdToken(), _jwt('ada', serial: 1));
      expect(count('token'), 0, reason: 'the life of the token is known');
      await restart();
      final restored = auth.currentUser!;
      final factor = (await restored.multiFactor.getEnrolledFactors()).single;
      expect(factor, isA<TotpMultiFactorInfo>());
      expect(factor.uid, 'totp-1');
      expect(factor.factorId, 'totp');
      expect(factor.displayName, 'Phone app');
      expect(
        factor.enrollmentTimestamp,
        DateTime.utc(2026, 12, 25, 10).millisecondsSinceEpoch / 1000 + 0.5,
      );

      answers['withdraw'] = (_) {
        account.remove('mfaInfo');
        return tokens('ada', serial: 2);
      };
      await restored.multiFactor.unenroll(multiFactorInfo: factor);

      expect(bodyOf('mfaEnrollment:withdraw'), {
        'idToken': _jwt('ada', serial: 1),
        'mfaEnrollmentId': 'totp-1',
      });
      expect(await restored.getIdToken(), _jwt('ada', serial: 2));
      expect(await restored.multiFactor.getEnrolledFactors(), isEmpty);
    });

    for (final (message, code) in [
      ('INVALID_CODE', 'invalid-verification-code'),
      ('UNVERIFIED_EMAIL : Need to verify email first.', 'unverified-email'),
      ('CREDENTIAL_TOO_OLD_LOGIN_AGAIN', 'requires-recent-login'),
      ('TOO_MANY_ATTEMPTS_TRY_LATER', 'too-many-requests'),
      ('OPERATION_NOT_ALLOWED : TOTP is off.', 'operation-not-allowed'),
    ]) {
      test('$message in the enrollment is $code', () async {
        final user = await signIn();
        final secret = await newSecret(user);
        answers['finalize'] = (_) => _error(message);

        final error = await failureOf(
          user.multiFactor.enroll(
            await TotpMultiFactorGenerator.getAssertionForEnrollment(
              secret,
              '1',
            ),
          ),
        );

        expect(error.code, code);
        expect(auth.currentUser, isNotNull);
      });
    }

    test('its removal keeps the user signed in if another request is refused '
        'in the meantime', () async {
      final user = await signIn();
      final arrival = Completer<void>();
      answers['withdraw'] = (_) => arrival.future.then((_) => tokens('ada'));
      answers['lookup'] = (body) => body['idToken'] == _jwt('ada')
          ? _error('TOKEN_EXPIRED')
          : {
              'users': [account],
            };

      final removal = user.multiFactor.unenroll(factorUid: 'totp-1');
      final reload = user.reload();
      await pumpEventQueue();
      arrival.complete();
      await Future.wait([removal, reload]);

      expect(await auth.currentUser!.getIdToken(), _jwt('ada', serial: 1));
    });

    test('completes a sign-in, also after a wrong code', () async {
      auth.tenantId = 'tenant';
      answers['signInWithPassword'] = (_) => pending([sms, totp]);

      final challenge = await challengeOf(signIn());

      expect(challenge.code, 'second-factor-required');
      expect(challenge.email, 'ada@example.com');
      expect(auth.currentUser, isNull);
      final hint = challenge.resolver.hints.single;
      expect(hint, isA<TotpMultiFactorInfo>());

      Future<UserCredential> resolve(String code) async =>
          await challenge.resolver.resolveSignIn(
            await TotpMultiFactorGenerator.getAssertionForSignIn(
              hint.uid,
              code,
            ),
          );
      answers['finalize'] = (_) => _error('INVALID_CODE');
      expect(
        (await failureOf(resolve('000000'))).code,
        'invalid-verification-code',
      );
      expect(auth.currentUser, isNull);

      answers['finalize'] = (_) => tokens('ada');
      final credential = await resolve('123456');

      expect(
        requests.map((request) => request.url.path),
        contains(endsWith('/v2/accounts/mfaSignIn:finalize')),
      );
      expect(bodyOf('mfaSignIn:finalize'), {
        'mfaPendingCredential': 'pending',
        'mfaEnrollmentId': 'totp-1',
        'totpVerificationInfo': {'verificationCode': '123456'},
        'tenantId': 'tenant',
      });
      expect(credential.user!.uid, 'ada');
      expect(credential.additionalUserInfo!.providerId, 'password');
      expect(await auth.currentUser!.getIdToken(), _jwt('ada', serial: 1));
      expect(count('token'), 0);
    });

    test('completes a reauthentication of the same user only', () async {
      final user = await signIn();
      answers['signInWithPassword'] = (_) => pending([totp]);
      final challenge = await challengeOf(
        user.reauthenticateWithCredential(
          EmailAuthProvider.credential(email: 'ada@example.com', password: 'x'),
        ),
      );
      final assertion = await TotpMultiFactorGenerator.getAssertionForSignIn(
        'totp-1',
        '123456',
      );

      answers['finalize'] = (_) => tokens('bob');
      final other = await failureOf(
        challenge.resolver.resolveSignIn(assertion),
      );
      expect(other.code, 'user-mismatch');
      expect(await user.getIdToken(), _jwt('ada'));

      answers['finalize'] = (_) => tokens('ada');
      await challenge.resolver.resolveSignIn(assertion);
      expect(await user.getIdToken(), _jwt('ada', serial: 1));
    });

    test('by SMS only is a clear error, without a resolver', () async {
      answers['signInWithPassword'] = (_) => pending([sms]);

      final error = await failureOf(signIn());

      expect(error, isNot(isA<FirebaseAuthMultiFactorException>()));
      expect(error.code, 'second-factor-required');
      expect(error.message, contains('TOTP'));
    });

    test('by SMS cannot be enrolled', () async {
      final user = await signIn();

      expect(
        user.multiFactor.enroll(
          PhoneMultiFactorGenerator.getAssertion(
            PhoneAuthProvider.credential(verificationId: 'x', smsCode: '1'),
          ),
        ),
        throwsUnimplementedError,
      );
    });

    test('is of the user who is signed in', () async {
      final user = await signIn();
      final session = await user.multiFactor.getSession();
      await auth.signOut();

      for (final call in [
        user.multiFactor.getSession(),
        user.multiFactor.getEnrolledFactors(),
        user.multiFactor.unenroll(factorUid: 'totp-1'),
        TotpMultiFactorGenerator.generateSecret(session),
      ]) {
        expect((await failureOf(call)).code, 'no-current-user');
      }
    });

    test('the URL of the secret is opened in an app', () async {
      final folder = sessions.parent.path;
      final script = File('$folder/open')
        ..writeAsStringSync('#!/bin/sh\necho "\$1" > "$folder/url"\n');
      Process.runSync('chmod', ['700', script.path]);
      const url = 'otpauth://totp/a:b?secret=S';

      await openOtpUrl(url, command: script.path);

      expect(File('$folder/url').readAsStringSync().trim(), url);
      for (final command in ['false', '$folder/missing']) {
        final error = await failureOf(openOtpUrl(url, command: command));
        expect(error.code, 'internal-error');
      }
      expect(openOtpUrl('https://example.com'), throwsArgumentError);
    });
  });

  group('emails', () {
    test('the settings are sent', () async {
      answers['sendOobCode'] = (_) => <String, Object?>{};

      await auth.sendSignInLinkToEmail(
        email: 'ada@example.com',
        actionCodeSettings: ActionCodeSettings(
          url: 'https://example.com',
          handleCodeInApp: true,
        ),
      );

      expect(bodyOf('sendOobCode'), {
        'requestType': 'EMAIL_SIGNIN',
        'email': 'ada@example.com',
        'continueUrl': 'https://example.com',
        'canHandleCodeInApp': true,
      });
    });

    test('a password is reset', () async {
      answers['sendOobCode'] = (_) => <String, Object?>{};
      answers['resetPassword'] = (_) => <String, Object?>{};

      await auth.sendPasswordResetEmail(email: 'ada@example.com');
      await auth.confirmPasswordReset(code: 'code', newPassword: 'new');

      expect(bodyOf('sendOobCode'), {
        'requestType': 'PASSWORD_RESET',
        'email': 'ada@example.com',
      });
      expect(bodyOf('resetPassword'), {
        'oobCode': 'code',
        'newPassword': 'new',
      });
    });

    test('a code is applied', () async {
      answers['update'] = (_) => <String, Object?>{};

      await auth.applyActionCode('code');

      expect(bodyOf('update'), {'oobCode': 'code'});
    });

    test('those of a user are sent with the ID token', () async {
      final user = await signIn();
      answers['sendOobCode'] = (_) => <String, Object?>{};

      await user.sendEmailVerification();
      expect(bodyOf('sendOobCode'), {
        'requestType': 'VERIFY_EMAIL',
        'idToken': _jwt('ada'),
      });

      await user.verifyBeforeUpdateEmail('new@example.com');
      expect(bodyOf('sendOobCode'), {
        'requestType': 'VERIFY_AND_CHANGE_EMAIL',
        'newEmail': 'new@example.com',
        'idToken': _jwt('ada'),
      });
    });

    test('a change of address names the new one and the old one', () async {
      answers['resetPassword'] = (_) => {
        'requestType': 'VERIFY_AND_CHANGE_EMAIL',
        'email': 'old@example.com',
        'newEmail': 'new@example.com',
      };

      final info = await auth.checkActionCode('code');

      expect(info.operation, ActionCodeInfoOperation.verifyAndChangeEmail);
      expect(info.data, {
        'email': 'new@example.com',
        'previousEmail': 'old@example.com',
      });
      expect(
        (await failureOf(auth.verifyPasswordResetCode('code'))).code,
        'invalid-action-code',
      );
    });
  });
}
