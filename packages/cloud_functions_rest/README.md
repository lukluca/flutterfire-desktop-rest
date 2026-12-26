# cloud_functions_rest

[`cloud_functions`](https://pub.dev/packages/cloud_functions) for Linux and Windows in pure Dart, over the [HTTPS protocol of callable functions](https://firebase.google.com/docs/functions/callable-reference).

Unofficial: not made or endorsed by Google. Part of [flutterfire-desktop-rest](https://github.com/lukluca/flutterfire-desktop-rest).

## Platforms

| Linux | Windows |
| :-: | :-: |
| yes | yes |

## Setup

Add the package next to `cloud_functions`, pinned to a commit. Flutter registers it by itself on Linux and Windows.

```yaml
dependencies:
  cloud_functions: ^7.1.0
  cloud_functions_rest:
    git:
      url: https://github.com/lukluca/flutterfire-desktop-rest
      ref: <commit>
      path: packages/cloud_functions_rest
  firebase_core: ^5.2.0
  firebase_core_rest: # needed on Linux
    git:
      url: https://github.com/lukluca/flutterfire-desktop-rest
      ref: <commit>
      path: packages/firebase_core_rest
```

Linux also needs [`firebase_core_rest`](https://github.com/lukluca/flutterfire-desktop-rest/tree/main/packages/firebase_core_rest); an app that does not target Linux can leave it out. Then use `FirebaseFunctions` as usual:

```dart
final result = await FirebaseFunctions.instance
    .httpsCallable('hello')
    .call<Object?>({'name': 'Ada'});
```

### ID token

Each call carries the ID token of `FirebaseAuth`'s current user. `firebase_auth` has no implementation on Linux, so there an app that signs users in must supply the token itself, before the first call:

```dart
if (Platform.isLinux) {
  // `readIdToken` stands for your own code; `null` means nobody is signed in.
  CloudFunctionsRest.idTokenSource = (app) => readIdToken();
}
```

Otherwise the calls go out without a token, and a debug build prints a warning.

## Limits

- **App Check:** no token is sent, because neither platform has an attestation provider. A function that enforces App Check refuses these calls.
- **Streaming callables** are not implemented.
- **Tokens over plain HTTP** are sent only to this machine (the emulator), unless `allowInsecureTokenAttachment` is set.
