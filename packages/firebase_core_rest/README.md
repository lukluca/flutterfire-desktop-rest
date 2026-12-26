# firebase_core_rest

[`firebase_core`](https://pub.dev/packages/firebase_core) for Linux in pure Dart. It keeps the Firebase apps and their options in memory, with no native SDK, for the packages that build on them, such as [`cloud_functions_rest`](https://github.com/lukluca/flutterfire-desktop-rest/tree/main/packages/cloud_functions_rest).

Unofficial: not made or endorsed by Google. Part of [flutterfire-desktop-rest](https://github.com/lukluca/flutterfire-desktop-rest).

## Platforms

| Linux | Windows |
| :-: | :-: |
| yes | no, use the official plugin |

## Setup

Add the package next to `firebase_core`, pinned to a commit. Flutter registers it by itself on Linux.

```yaml
dependencies:
  firebase_core: ^5.2.0
  firebase_core_rest:
    git:
      url: https://github.com/lukluca/flutterfire-desktop-rest
      ref: <commit>
      path: packages/firebase_core_rest
```

Then use `Firebase` as usual, always passing the `options`:

```dart
await Firebase.initializeApp(
  options: const FirebaseOptions(
    apiKey: '...',
    appId: '...',
    messagingSenderId: '...',
    projectId: '...',
  ),
);
```

The FlutterFire CLI does not generate any options for Linux; those of the Web or Windows app work.

## Limits

- **Options are required:** there is no native configuration file to read them from.
- **Automatic data collection** is always off, and switching it has no effect.
- **Other Firebase products** need their own Linux implementation: see the [table of packages](https://github.com/lukluca/flutterfire-desktop-rest#readme).
