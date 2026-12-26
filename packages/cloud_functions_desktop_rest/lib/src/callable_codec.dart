/// The JSON of the callable protocol, see
/// https://firebase.google.com/docs/functions/callable-reference.
library;

const _int64Type = 'type.googleapis.com/google.protobuf.Int64Value';
const _uint64Type = 'type.googleapis.com/google.protobuf.UInt64Value';

/// The largest integer a JSON number carries without losing digits.
const _maxSafeInteger = 9007199254740991;

/// [value] as the protocol sends it: an integer a JSON number cannot carry
/// exactly travels as a typed string.
Object? encodeCallableValue(Object? value) => switch (value) {
  final int number when number > _maxSafeInteger || number < -_maxSafeInteger =>
    {'@type': _int64Type, 'value': '$number'},
  final List<Object?> list => [
    for (final item in list) encodeCallableValue(item),
  ],
  final Map<Object?, Object?> map => {
    for (final entry in map.entries)
      '${entry.key}': encodeCallableValue(entry.value),
  },
  _ => value,
};

/// The inverse of [encodeCallableValue], for a decoded JSON [value]. Throws a
/// [FormatException] for a typed integer that is not one, or that its type
/// cannot hold.
///
/// An unsigned integer above the largest [int] is a [BigInt].
Object? decodeCallableValue(Object? value) => switch (value) {
  {'@type': _int64Type, 'value': final Object? number} => int.parse('$number'),
  {'@type': _uint64Type, 'value': final Object? number} => _parseUint64(
    '$number',
  ),
  final List<Object?> list => [
    for (final item in list) decodeCallableValue(item),
  ],
  final Map<Object?, Object?> map => <String, Object?>{
    for (final entry in map.entries)
      '${entry.key}': decodeCallableValue(entry.value),
  },
  _ => value,
};

Object _parseUint64(String source) {
  final number = BigInt.parse(source);
  if (number.isNegative || number.bitLength > 64) {
    throw FormatException('Not an unsigned 64-bit integer', source);
  }
  return number.isValidInt ? number.toInt() : number;
}

/// The error code of a failed response with no usable error in its body.
String codeForHttpStatus(int status) => switch (status) {
  400 => 'invalid-argument',
  401 => 'unauthenticated',
  403 => 'permission-denied',
  404 => 'not-found',
  409 => 'aborted',
  429 => 'resource-exhausted',
  499 => 'cancelled',
  500 => 'internal',
  501 => 'unimplemented',
  503 => 'unavailable',
  504 => 'deadline-exceeded',
  _ => 'unknown',
};

const _codes = {
  'cancelled',
  'unknown',
  'invalid-argument',
  'deadline-exceeded',
  'not-found',
  'already-exists',
  'permission-denied',
  'resource-exhausted',
  'failed-precondition',
  'aborted',
  'out-of-range',
  'unimplemented',
  'internal',
  'unavailable',
  'data-loss',
  'unauthenticated',
};

/// The code of the `status` an error body names (`NOT_FOUND` is `not-found`),
/// `null` when it is not one the protocol knows.
String? codeForErrorStatus(Object? status) {
  if (status is! String) return null;
  final code = status.toLowerCase().replaceAll('_', '-');
  return _codes.contains(code) ? code : null;
}
