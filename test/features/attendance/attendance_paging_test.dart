import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/attendance/data/firestore_attendance_repository.dart';
import 'package:workaxis/features/attendance/data/firestore_attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/presentation/controllers/attendance_controller.dart';

import '../../helpers/access_fixtures.dart';
import '../../helpers/fake_data_gateway.dart';

void main() {
  test(
    'a manager sees corrections beyond one page without seeing other branches',
    () async {
      final firestore = FakeFirebaseFirestore();
      final collection = firestore.collection('attendance_corrections');
      final size = FirestoreAttendanceExceptionsRepository.maxPerQuery;
      for (var index = 0; index <= size; index++) {
        await collection
            .doc('correction-${index.toString().padLeft(3, '0')}')
            .set({
              'organizationId': 'org-acme',
              'branchId': 'br-01',
              'employeeId': 'employee-$index',
              'status': 'pending',
            });
      }
      await collection.doc('other-branch').set({
        'organizationId': 'org-acme',
        'branchId': 'br-02',
        'employeeId': 'another-employee',
        'status': 'pending',
      });
      final repository = FirestoreAttendanceExceptionsRepository(
        gateway: FakeDataGateway(),
        firestore: firestore,
      );
      final results = await repository.getPendingCorrections(
        access: branchManagerAccess(),
        activeBranchId: 'br-01',
      );
      expect(results, hasLength(size + 1));
      expect(
        results.map((item) => item.employeeId),
        contains('employee-$size'),
      );
    },
  );
  test(
    'attendance reads past 500 records without omissions or duplicates',
    () async {
      final firestore = FakeFirebaseFirestore();
      for (var i = 0; i < 501; i++) {
        await firestore.collection('attendance_entries').doc('entry-$i').set({
          'organizationId': 'org-acme',
          'branchId': 'br-01',
          'employeeId': 'emp-$i',
          'workDateString': '2026-11-07',
          'status': i == 500 ? 'late' : 'present',
        });
      }
      final repo = FirestoreAttendanceRepository(firestore: firestore);
      final entries = await repo.getAttendance(
        access: branchManagerAccess(),
        date: DateTime(2026, 11, 7),
        activeBranchId: 'br-01',
      );
      expect(entries, hasLength(501));
      expect(entries.map((e) => e.id).toSet(), hasLength(501));
      expect(entries.any((e) => e.employeeId == 'emp-500'), isTrue);

      final controller = AttendanceController(repository: repo);
      addTearDown(controller.dispose);
      final partialCounts = <int>[];
      controller.addListener(() {
        if (controller.isLoadingRemaining) {
          partialCounts.add(controller.entries.length);
        }
      });
      await controller.loadAttendance(
        access: branchManagerAccess(),
        date: DateTime(2026, 11, 7),
        activeBranchId: 'br-01',
      );
      expect(partialCounts, [FirestoreAttendanceRepository.maxEntriesPerQuery]);
      expect(controller.entries, hasLength(501));
      expect(controller.lateCount, 1);
      expect(controller.isLoadingRemaining, isFalse);
    },
  );
}
