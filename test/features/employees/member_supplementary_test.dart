import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/employees/domain/models/family_member.dart';
import 'package:workaxis/features/employees/domain/models/member_document.dart';
import 'package:workaxis/features/employees/domain/policies/member_supplementary_validator.dart';
import 'package:workaxis/features/employees/presentation/screens/widgets/employee_documents_section.dart';
import 'package:workaxis/features/employees/presentation/screens/widgets/employee_family_section.dart';

void main() {
  group('MemberDocument', () {
    test('round-trips through json and omits a blank label', () {
      const document = MemberDocument(
        type: MemberDocumentType.passport,
        url: 'organizations/o/aadhaar-documents/1.jpg',
        name: '  ',
      );
      expect(document.toJson().containsKey('name'), isFalse);
      final parsed = MemberDocument.fromJson({
        'type': 'passport',
        'url': 'u',
        'name': 'Spare',
      });
      expect(parsed?.type, MemberDocumentType.passport);
      expect(parsed?.displayName, 'Spare');
    });

    test(
      'an unknown type reads as other; an entry without a file is skipped',
      () {
        expect(
          MemberDocument.fromJson({'type': 'visa', 'url': 'u'})?.type,
          MemberDocumentType.other,
        );
        expect(MemberDocument.fromJson({'type': 'pan'}), isNull);
        expect(MemberDocument.fromJson('nope'), isNull);
      },
    );
  });

  group('FamilyMember', () {
    test('round-trips and omits a blank phone', () {
      const member = FamilyMember(name: 'Ravi', relationship: 'Son');
      expect(member.toJson(), {'name': 'Ravi', 'relationship': 'Son'});
      expect(
        FamilyMember.fromJson({'name': 'Ravi', 'relationship': 'Son'}),
        member,
      );
    });

    test('skips entries without a name or relationship', () {
      expect(FamilyMember.fromJson({'name': 'Ravi'}), isNull);
      expect(FamilyMember.fromJson({'relationship': 'Son'}), isNull);
    });
  });

  group('MemberSupplementaryValidator', () {
    test('accepts empty sections', () {
      expect(MemberSupplementaryValidator.documents(const []), isNull);
      expect(MemberSupplementaryValidator.familyMembers(const []), isNull);
    });

    test('a document row must have its photo', () {
      final error = MemberSupplementaryValidator.documents(const [
        MemberDocument(type: MemberDocumentType.pan, url: ''),
      ]);
      expect(error, contains('PAN card'));
    });

    test('a family row needs a name, a relationship and a valid phone', () {
      String? check(FamilyMember m) =>
          MemberSupplementaryValidator.familyMembers([m]);
      expect(
        check(const FamilyMember(name: '', relationship: 'Son')),
        isNotNull,
      );
      expect(
        check(const FamilyMember(name: 'Ravi', relationship: '')),
        isNotNull,
      );
      expect(
        check(
          const FamilyMember(name: 'Ravi', relationship: 'Son', phone: '12'),
        ),
        isNotNull,
      );
      expect(
        check(
          const FamilyMember(
            name: 'Ravi',
            relationship: 'Son',
            phone: '+91 98765 43210',
          ),
        ),
        isNull,
      );
    });

    test('limits the number of rows', () {
      final docs = List.generate(
        MemberSupplementaryValidator.maxDocuments + 1,
        (_) => const MemberDocument(type: MemberDocumentType.pan, url: 'u'),
      );
      expect(MemberSupplementaryValidator.documents(docs), isNotNull);
    });

    test('normalizing drops blank rows and tidies the phone', () {
      final family = MemberSupplementaryValidator.normalizedFamilyMembers(
        const [
          FamilyMember(
            name: ' Asha ',
            relationship: 'Spouse',
            phone: '+91 98765 43210',
          ),
          FamilyMember(name: ' ', relationship: ''),
        ],
      );
      expect(family, [
        const FamilyMember(
          name: 'Asha',
          relationship: 'Spouse',
          phone: '+919876543210',
        ),
      ]);
    });
  });

  group('sections', () {
    Widget host(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

    testWidgets('documents: add, type a label, then remove', (tester) async {
      List<MemberDocument>? latest;
      await tester.pumpWidget(
        host(
          EmployeeDocumentsSection(
            initial: const [],
            onChanged: (value) => latest = value,
          ),
        ),
      );
      expect(find.textContaining('Document #'), findsNothing);

      await tester.tap(find.text('Add document'));
      await tester.pump();
      expect(find.text('Document #1'), findsOneWidget);
      expect(latest, hasLength(1));
      expect(latest!.single.url, isEmpty);

      await tester.enterText(find.byType(TextField).first, 'Spare');
      expect(latest!.single.name, 'Spare');

      await tester.tap(find.byTooltip('Remove document #1'));
      await tester.pump();
      expect(find.text('Document #1'), findsNothing);
      expect(latest, isEmpty);
    });

    testWidgets('documents: shows the saved rows and an error', (tester) async {
      await tester.pumpWidget(
        host(
          EmployeeDocumentsSection(
            initial: const [
              MemberDocument(type: MemberDocumentType.voterId, url: 'u'),
            ],
            onChanged: (_) {},
            errorText: 'Attach a photo',
          ),
        ),
      );
      expect(find.text('Document #1'), findsOneWidget);
      expect(find.text('Attach a photo'), findsOneWidget);
    });

    testWidgets('family: add a member and report what was typed', (
      tester,
    ) async {
      List<FamilyMember>? latest;
      await tester.pumpWidget(
        host(
          EmployeeFamilySection(
            initial: const [],
            onChanged: (value) => latest = value,
          ),
        ),
      );
      await tester.tap(find.text('Add family member'));
      await tester.pump();
      expect(find.text('Family member #1'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Asha');
      expect(latest!.single.name, 'Asha');
      // Nothing chosen yet: reported blank so the policy can reject it.
      expect(latest!.single.relationship, isEmpty);

      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Spouse').last);
      await tester.pumpAndSettle();
      expect(latest!.single.relationship, 'Spouse');
    });

    testWidgets('family: keeps a relationship from another client', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          EmployeeFamilySection(
            initial: const [FamilyMember(name: 'Meena', relationship: 'Aunt')],
            onChanged: (_) {},
          ),
        ),
      );
      expect(find.text('Aunt'), findsOneWidget);
    });
  });
}
