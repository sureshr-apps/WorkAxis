import 'dart:convert';

import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/core/errors/validation_exception.dart';
import 'package:workaxis/core/ids/request_ids.dart';

/// Makes create calls safe to retry.
///
/// Each distinct create (operation + variables) gets a `requestId` that is
/// kept until a call with it succeeds or fails with a non-retryable error.
/// Submitting the same details again after a transient failure or lost response
/// reuses the id, so the server returns what the first attempt saved instead of
/// saving it twice. A success clears the id, so a later identical submission is
/// a new record.
class IdempotentCreates {
  IdempotentCreates({String Function()? newRequestId})
    : _newRequestId = newRequestId ?? RequestIds.uuidV4;

  static const int _maxPending = 100;

  final String Function() _newRequestId;
  final Map<String, String> _pending = {};

  /// Calls [send] with [vars] plus a `requestId` for this create.
  Future<T> run<T>(
    String operation,
    Map<String, Object?> vars,
    Future<T> Function(Map<String, Object?> varsWithRequestId) send,
  ) async {
    final key = '$operation ${jsonEncode(_canonicalize(vars))}';
    if (!_pending.containsKey(key) && _pending.length >= _maxPending) {
      _pending.remove(_pending.keys.first);
    }
    final requestId = _pending.putIfAbsent(key, _newRequestId);
    try {
      final result = await send({...vars, 'requestId': requestId});
      if (_pending[key] == requestId) _pending.remove(key);
      return result;
    } on ValidationException {
      if (_pending[key] == requestId) _pending.remove(key);
      rethrow;
    } on AccessResolutionException {
      if (_pending[key] == requestId) _pending.remove(key);
      rethrow;
    } on ArgumentError {
      if (_pending[key] == requestId) _pending.remove(key);
      rethrow;
    }
  }

  /// Clears any pending request IDs (e.g. on sign-out).
  void clear() => _pending.clear();

  static Object? _canonicalize(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: _canonicalize(value[k])};
    }
    if (value is List) return [for (final item in value) _canonicalize(item)];
    if (value is DateTime) return value.toIso8601String();
    return value;
  }
}
