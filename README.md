# flutterfire-desktop-rest

[FlutterFire](https://firebase.flutter.dev) on the desktop platforms the official plugins do not cover, in pure Dart over the Firebase REST APIs. An app keeps using `Firebase`, `FirebaseFunctions` and so on: these packages plug in below them, through the official platform interfaces.

Unofficial: not made or endorsed by Google. Work in progress, not published on pub.dev.

| Package | Implements | Linux | Windows |
| --- | --- | :-: | :-: |
| [`firebase_core_rest`](packages/firebase_core_rest) | `firebase_core` | yes | no, use the official plugin |
| [`cloud_functions_rest`](packages/cloud_functions_rest) | `cloud_functions` | yes | yes |
| Authentication | `firebase_auth` | planned | planned, optional |
| Firestore | `cloud_firestore` | planned | no, use the official plugin |

So far the packages have only been run by the tests below, not yet inside an app on Linux or Windows.

## Use

Add the packages next to the official ones, pinned to a commit. Flutter registers them by itself on the platforms of the table.

```yaml
dependencies:
  cloud_functions_rest:
    git:
      url: https://github.com/lukluca/flutterfire-desktop-rest
      ref: <commit>
      path: packages/cloud_functions_rest
```

- **Options:** on Linux `Firebase.initializeApp` needs its `options`. The FlutterFire CLI does not generate any for Linux; those of the Web or Windows app work.
- **ID token:** calls carry no ID token until `CloudFunctionsRest.idTokenSource` is set, before the first call. `cloud_functions_rest` does not depend on `firebase_auth`, so an app that only uses Functions does not get it. Where `firebase_auth` has an implementation (Windows, today), use its current user:

  ```dart
  CloudFunctionsRest.idTokenSource = (app) async =>
      await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();
  ```

  Elsewhere (Linux, today), return a token obtained another way.

## Limits

- **App Check:** no token is sent, because neither platform has an attestation provider. A function that enforces App Check refuses these calls.
- **Streaming callables** are not implemented.
- **Tokens over plain HTTP** are sent only to this machine (the emulator), unless `allowInsecureTokenAttachment` is set.

## Tests

```bash
flutter pub get
flutter analyze
(cd packages/firebase_core_rest && flutter test)
(cd packages/cloud_functions_rest && flutter test)
tool/emulator-tests.sh   # Auth and Functions emulators; needs the Firebase CLI and Node 22
```
