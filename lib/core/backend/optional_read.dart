import 'dart:developer' as developer;

import 'package:cloud_firestore/cloud_firestore.dart';

/// Runs a Firestore read of optional data, returning null when the rules deny
/// it. Other failures (network, unavailable) still propagate.
///
/// Used where the read only enriches something already loaded, so one denied
/// document must not fail the whole screen.
Future<T?> readOrNullIfDenied<T>(
  Future<T?> Function() read, {
  required String what,
}) async {
  try {
    return await read();
  } on FirebaseException catch (error, stackTrace) {
    if (error.code != 'permission-denied') rethrow;
    developer.log(
      '$what is not readable; continuing without it.',
      name: 'workaxis.optional_read',
      error: error,
      stackTrace: stackTrace,
    );
    return null;
  }
}
