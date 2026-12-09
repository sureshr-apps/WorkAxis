import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/backend/optional_read.dart';

FirebaseException _failure(String code) =>
    FirebaseException(plugin: 'cloud_firestore', code: code);

void main() {
  group('readOrNullIfDenied', () {
    test('returns the value when the read succeeds', () async {
      final value = await readOrNullIfDenied<int>(
        () async => 7,
        what: 'Number',
      );
      expect(value, 7);
    });

    test('returns null when the rules deny the read', () async {
      final value = await readOrNullIfDenied<int>(
        () async => throw _failure('permission-denied'),
        what: 'Number',
      );
      expect(value, isNull);
    });

    test('still reports other failures', () async {
      await expectLater(
        readOrNullIfDenied<int>(
          () async => throw _failure('unavailable'),
          what: 'Number',
        ),
        throwsA(
          isA<FirebaseException>().having((e) => e.code, 'code', 'unavailable'),
        ),
      );
    });
  });
}
