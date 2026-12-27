/// The values of the Firestore REST API, see
/// https://firebase.google.com/docs/firestore/reference/rest/v1/Value.
library;

import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart';

/// What `FieldValue.serverTimestamp()` holds.
class ServerTimestamp {
  /// Creates the only value there is.
  const ServerTimestamp();

  @override
  String toString() => 'serverTimestamp';
}

/// [data] as the API wants it: the values in `fields`, and apart the paths of
/// the ones that the server sets to the time of the request.
///
/// Throws an [UnimplementedError] for a type of Firestore that this package
/// does not support, and an [ArgumentError] for one that is not of Firestore,
/// or for a server timestamp inside a list.
({Map<String, Object?> fields, List<String> serverTimestamps}) encodeDocument(
  Map<String, Object?> data,
) {
  final serverTimestamps = <String>[];
  final fields = _encodeFields(data, const [], serverTimestamps);
  return (fields: fields, serverTimestamps: serverTimestamps);
}

/// [serverTimestamps] is `null` inside a list, where they cannot be.
Map<String, Object?> _encodeFields(
  Map<Object?, Object?> map,
  List<String> parents,
  List<String>? serverTimestamps,
) {
  final fields = <String, Object?>{};
  for (final MapEntry(:key, :value) in map.entries) {
    if (key is! String) {
      throw ArgumentError.value(
        key,
        _pathOf(parents),
        'The keys of a map must be strings',
      );
    }
    final path = [...parents, key];
    if (_isServerTimestamp(value) && serverTimestamps != null) {
      serverTimestamps.add(_pathOf(path));
    } else {
      fields[key] = _encodeValue(value, path, serverTimestamps);
    }
  }
  return fields;
}

bool _isServerTimestamp(Object? value) =>
    value is FieldValuePlatform &&
    FieldValuePlatform.getDelegate(value) is ServerTimestamp;

Map<String, Object?> _encodeValue(
  Object? value,
  List<String> path,
  List<String>? serverTimestamps,
) => switch (value) {
  null => {'nullValue': null},
  final bool value => {'booleanValue': value},
  // A string, because a JSON number cannot carry them all.
  final int value => {'integerValue': '$value'},
  // JSON has no number for NaN and the infinities.
  final double value => {'doubleValue': value.isFinite ? value : '$value'},
  final String value => {'stringValue': value},
  final Timestamp value => {'timestampValue': _formatTimestamp(value)},
  final DateTime value => {
    'timestampValue': _formatTimestamp(Timestamp.fromDate(value)),
  },
  final Iterable<Object?> list => {
    'arrayValue': {
      'values': [for (final item in list) _encodeValue(item, path, null)],
    },
  },
  final Map<Object?, Object?> map => {
    'mapValue': {'fields': _encodeFields(map, path, serverTimestamps)},
  },
  GeoPoint() ||
  Blob() ||
  VectorValue() ||
  DocumentReferencePlatform() => throw _unsupported('$value', path),
  // The other field values have no factory, so this one is in a list.
  FieldValuePlatform() => throw ArgumentError.value(
    value,
    _pathOf(path),
    'A server timestamp cannot be inside a list',
  ),
  _ => throw ArgumentError.value(
    value,
    _pathOf(path),
    'Firestore has no type for a ${value.runtimeType}',
  ),
};

/// The inverse of [encodeDocument], for the `fields` of a document.
///
/// Throws an [UnimplementedError] for a type that this package does not
/// support, and a [FormatException] for a value that cannot be read.
Map<String, Object?> decodeFields(Map<String, Object?> fields) =>
    _decodeFields(fields, const []);

Map<String, Object?> _decodeFields(
  Map<String, Object?> fields,
  List<String> parents,
) => {
  for (final MapEntry(:key, :value) in fields.entries)
    key: _decodeValue(value, [...parents, key]),
};

Object? _decodeValue(Object? value, List<String> path) => switch (value) {
  {'nullValue': _} => null,
  {'booleanValue': final bool value} => value,
  {'integerValue': final Object value} => int.parse('$value'),
  {'doubleValue': final num value} => value.toDouble(),
  {'doubleValue': final String value} => double.parse(value),
  {'stringValue': final String value} => value,
  {'timestampValue': final String value} => _parseTimestamp(value),
  // An empty list, or map, may come without its content.
  {'arrayValue': final Map<String, Object?> array} => [
    for (final item in array['values'] as List<Object?>? ?? const [])
      _decodeValue(item, path),
  ],
  {'mapValue': {'fields': {'__type__': {'stringValue': '__vector__'}}}} =>
    throw _unsupported('a vector', path),
  {'mapValue': final Map<String, Object?> map} => _decodeFields(
    map['fields'] as Map<String, Object?>? ?? const {},
    path,
  ),
  {'geoPointValue': _} => throw _unsupported('a geographical point', path),
  {'bytesValue': _} => throw _unsupported('a blob', path),
  {'referenceValue': _} => throw _unsupported('a reference', path),
  _ => throw FormatException('Not a value of Firestore', value),
};

UnimplementedError _unsupported(String value, List<String> path) =>
    UnimplementedError(
      'The field ${_pathOf(path)} is $value, a type that '
      'cloud_firestore_desktop_rest does not support',
    );

final _simpleName = RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]*$');

/// The path of a field as the API writes it: a name that is not a simple one
/// goes between backticks.
String _pathOf(List<String> names) => [
  for (final name in names)
    if (_simpleName.hasMatch(name))
      name
    else
      '`${name.replaceAll(r'\', r'\\').replaceAll('`', r'\`')}`',
].join('.');

/// Like `2026-01-31T10:20:30.123456789Z`.
String _formatTimestamp(Timestamp timestamp) {
  final seconds = DateTime.fromMillisecondsSinceEpoch(
    timestamp.seconds * 1000,
    isUtc: true,
  ).toIso8601String().split('.').first;
  final nanoseconds = '${timestamp.nanoseconds}'.padLeft(9, '0');
  return '$seconds.${nanoseconds}Z';
}

final _timestamp = RegExp(r'^([^.]+?)(?:\.(\d{1,9}))?Z$');

/// Not with [DateTime] alone, which stops at the microseconds.
Timestamp _parseTimestamp(String source) {
  final match = _timestamp.firstMatch(source);
  if (match == null) throw FormatException('Not a timestamp', source);
  return Timestamp(
    DateTime.parse('${match[1]}Z').millisecondsSinceEpoch ~/ 1000,
    int.parse((match[2] ?? '').padRight(9, '0')),
  );
}
