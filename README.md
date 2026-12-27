# flutterfire-desktop-rest

[FlutterFire](https://firebase.flutter.dev) on the desktop platforms the official plugins do not cover, in pure Dart over the Firebase REST APIs. An app keeps using `Firebase`, `FirebaseFunctions` and so on: these packages plug in below them, through the official platform interfaces.

Unofficial: not made or endorsed by Google. Work in progress.

| Package | Implements | Linux | Windows |
| --- | --- | :-: | :-: |
| [`firebase_core_desktop_rest`](packages/firebase_core_desktop_rest) | `firebase_core` | yes | no, use the official plugin |
| [`cloud_functions_desktop_rest`](packages/cloud_functions_desktop_rest) | `cloud_functions` | yes | yes |
| [`firebase_auth_desktop_rest`](packages/firebase_auth_desktop_rest) | `firebase_auth` | yes | no, use the official plugin |
| [`cloud_firestore_desktop_rest`](packages/cloud_firestore_desktop_rest) | `cloud_firestore` | [single documents](packages/cloud_firestore_desktop_rest#what-works) | no, use the official plugin |

## Use

Add the packages next to the official ones. Flutter registers them by itself on the platforms of the table.

```yaml
dependencies:
  firebase_core_desktop_rest: ^0.1.0 # needed on Linux
  firebase_auth_desktop_rest: ^0.1.0 # needed on Linux to sign users in
  cloud_functions_desktop_rest: ^0.1.0
  cloud_firestore_desktop_rest: ^0.1.0 # needed on Linux to use Firestore
```

- **Core:** Linux needs `firebase_core_desktop_rest`; without it `Firebase.initializeApp` fails with a `channel-error`. Windows uses the official `firebase_core`, so an app that does not target Linux can leave it out.
- **Options:** on Linux `Firebase.initializeApp` needs its `options`. The FlutterFire CLI does not generate any for Linux; those of the Web or Windows app work.
- **ID token:** calls carry no ID token until `CloudFunctionsRest.idTokenSource` is set, before the first call; a debug build prints a warning if it is not. `cloud_functions_desktop_rest` does not depend on `firebase_auth`, so an app that only uses Functions does not get it. An app with `firebase_auth` uses its current user:

  ```dart
  CloudFunctionsRest.idTokenSource = (app) async =>
      await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();
  ```

  An app that signs nobody in can set `(_) async => null` to silence the warning.

  `cloud_firestore_desktop_rest` works in the same way, with its own `CloudFirestoreRest.idTokenSource`.

- **Session:** on Linux the signed-in user is kept in a file encrypted with a key in the system keyring, or in memory only where there is no keyring: see [`firebase_auth_desktop_rest`](packages/firebase_auth_desktop_rest#where-the-session-is-kept).

## Limits

- **Firestore:** only single documents, read, written whole and deleted. No queries, `snapshots()`, `update()`, batches, transactions or offline cache: they throw an `UnimplementedError`.
- **Authentication:** no sign-in in a browser window or phone numbers on Linux, not even as a second factor: multi-factor authentication works with authenticator apps (TOTP) only.
- **App Check:** no token is sent, because neither platform has an attestation provider. A function that enforces App Check refuses these calls, and so does Firestore when the project enforces it.
- **Streaming callables** are not implemented.
- **Large unsigned integers:** a `UInt64Value` above 9223372036854775807, the largest Dart `int`, is returned as a `BigInt`; smaller ones are an `int`. A `BigInt` can be received but not sent: `cloud_functions` does not accept it as a parameter, so send it as a `String`.
- **Tokens over plain HTTP** are sent only to this machine (the emulator), unless `allowInsecureTokenAttachment` is set on `FirebaseFunctions`; a debug build prints a warning when it holds one back.

## Tests

```bash
flutter pub get
flutter analyze
(cd packages/firebase_core_desktop_rest && flutter test)
(cd packages/firebase_auth_desktop_rest && flutter test)
(cd packages/cloud_functions_desktop_rest && flutter test)
(cd packages/cloud_firestore_desktop_rest && flutter test)

# With the Auth, Firestore and Functions emulators (Firebase CLI, Node 22 and Java 21):
tool/with-emulators.sh bash ../tool/emulator-tests.sh
tool/with-emulators.sh bash ../tool/smoke-test.sh linux     # on Linux
tool/with-emulators.sh bash ../tool/smoke-test.sh windows   # on Windows

# With a real keyring, on Linux (dbus-run-session and gnome-keyring-daemon):
tool/keyring-tests.sh

# With the minimum Flutter version of the packages in PATH, instead of the one in .fvmrc:
tool/minimum-version.sh test
```

The smoke test builds [`smoke_app`](smoke_app), a real desktop app with the packages. CI runs everything on every push.

## Releases

Each package has its own version and tag. To publish one:

1. In a pull request, raise the `version` in its `pubspec.yaml` and describe it in its `CHANGELOG.md`.
2. Once it is merged and CI is green on `main`, push the tag `<package>-v<version>` on that commit:

   ```bash
   git tag firebase_core_desktop_rest-v0.2.0
   git push origin firebase_core_desktop_rest-v0.2.0
   ```

GitHub Actions then publishes it on pub.dev, with no stored password. When one package needs the new version of another, publish that one first.
