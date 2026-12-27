# cloud_firestore_desktop_rest

[`cloud_firestore`](https://pub.dev/packages/cloud_firestore) for Linux in pure Dart, over the [Firestore REST API](https://firebase.google.com/docs/firestore/reference/rest). This first version only has **single documents**: no queries and no real-time updates.

Unofficial: not made or endorsed by Google. Part of [flutterfire-desktop-rest](https://github.com/lukluca/flutterfire-desktop-rest).

## Platforms

| Linux | Windows |
| :-: | :-: |
| yes | no, use the official plugin |

## Setup

Add the package next to `cloud_firestore`, with [`firebase_core_desktop_rest`](https://pub.dev/packages/firebase_core_desktop_rest). Flutter registers them by itself on Linux.

```yaml
dependencies:
  cloud_firestore: ^7.2.0
  cloud_firestore_desktop_rest: ^0.1.0
  firebase_core: ^5.2.0
  firebase_core_desktop_rest: ^0.1.0
```

Then use `FirebaseFirestore` as usual:

```dart
final document = FirebaseFirestore.instance.doc('users/ada');
await document.set({'name': 'Ada', 'at': FieldValue.serverTimestamp()});
final snapshot = await document.get();
```

### ID token

The Security Rules see nobody signed in until `CloudFirestoreRest.idTokenSource` is set, before the first request; a debug build prints a warning if it is not. This package does not depend on `firebase_auth`. An app that uses it, on Linux with [`firebase_auth_desktop_rest`](https://pub.dev/packages/firebase_auth_desktop_rest), sets:

```dart
CloudFirestoreRest.idTokenSource = (app) async =>
    await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();
```

An app that signs nobody in can set `(_) async => null` to silence the warning.

## What works

- **Documents:** `get()`, `set()` without options, `delete()`, and `add()` of a collection. A document that does not exist is a snapshot with `exists` false.
- **Values:** strings, booleans, integers, doubles, `null`, lists, nested maps, `Timestamp` (a `DateTime` is sent as one) and `FieldValue.serverTimestamp()`.
- **Databases** other than the default one, and the **Firestore emulator**.

## Limits

- **Everything else** throws an `UnimplementedError`: queries, `snapshots()`, `update()`, `set()` with merge, batches, transactions, the other field values.
- **Other types of value:** `GeoPoint`, `Blob`, `VectorValue` and references throw an `UnimplementedError`, both when written and when a document that has one is read.
- **No offline cache:** without a network a request fails with `unavailable`, and a write is not kept for later. `Settings(persistenceEnabled: true)` and `Source.cache` throw an `UnimplementedError`.
- **Timeout:** a request fails with `deadline-exceeded` after 30 seconds. A write may have reached the server all the same.
- **App Check:** no token is sent. A project that enforces it for Firestore refuses the requests.
- **Tokens over plain HTTP** are sent only to this machine (the emulator); a debug build prints a warning when it holds one back.
