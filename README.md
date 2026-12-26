# flutterfire-desktop-rest

[FlutterFire](https://firebase.flutter.dev) on the desktop platforms the official plugins do not cover, in pure Dart over the Firebase REST APIs. An app keeps using `Firebase`, `FirebaseFunctions` and so on: these packages plug in below them, through the official platform interfaces.

Unofficial: not made or endorsed by Google. Work in progress, not published on pub.dev.

| Package | Implements | Linux | Windows |
| --- | --- | :-: | :-: |
| [`firebase_core_rest`](packages/firebase_core_rest) | `firebase_core` | yes | no, use the official plugin |
| [`cloud_functions_rest`](packages/cloud_functions_rest) | `cloud_functions` | yes | yes |
| Authentication | `firebase_auth` | planned | planned, optional |
| Firestore | `cloud_firestore` | planned | no, use the official plugin |

Besides the tests below, the packages have run inside a debug app on Linux, calling a function on a local stub server. They have not yet run inside an app on Windows.

## Use

Add the packages next to the official ones, pinned to a commit. Flutter registers them by itself on the platforms of the table.

```yaml
dependencies:
  firebase_core_rest: # needed on Linux
    git:
      url: https://github.com/lukluca/flutterfire-desktop-rest
      ref: <commit>
      path: packages/firebase_core_rest
  cloud_functions_rest:
    git:
      url: https://github.com/lukluca/flutterfire-desktop-rest
      ref: <commit>
      path: packages/cloud_functions_rest
```

- **Core:** Linux needs `firebase_core_rest`; without it `Firebase.initializeApp` fails with a `channel-error`. Windows uses the official `firebase_core`, so an app that does not target Linux can leave it out.
- **Options:** on Linux `Firebase.initializeApp` needs its `options`. The FlutterFire CLI does not generate any for Linux; those of the Web or Windows app work.
- **ID token:** each call carries the token of `FirebaseAuth`'s current user. Where `firebase_auth` has no implementation (Linux, today), set `CloudFunctionsRest.idTokenSource` before the first call.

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
