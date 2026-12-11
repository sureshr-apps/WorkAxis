import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/backend/account_callables.dart';
import 'package:workaxis/core/storage/attachment_storage.dart';
import 'package:workaxis/core/storage/attachment_uploader.dart';
import 'package:workaxis/features/employees/data/sql_connect_organization_members_repository.dart';
import 'package:workaxis/features/employees/domain/models/family_member.dart';
import 'package:workaxis/features/employees/domain/models/member_document.dart';

import '../../contracts/acme_scenario.dart';
import '../../helpers/fake_identity_server.dart';

class _FakeStorage implements AttachmentStorage {
  final List<AttachmentKind> kinds = [];

  @override
  Future<String> upload({
    required String localPath,
    required String organizationId,
    required AttachmentKind kind,
  }) async {
    kinds.add(kind);
    return 'organizations/$organizationId/${kind.folder}/${kinds.length}.jpg';
  }

  @override
  Future<String> resolveUrl(String reference) async => reference;
}

void main() {
  test(
    'saveMember stores picked photos and never sends device paths',
    () async {
      final server = FakeIdentityServer(acmeMemberSeed());
      final storage = _FakeStorage();
      final repo = SqlConnectOrganizationMembersRepository(
        dataSource: FakeMembersDataSource(server),
        accounts: AccountCallables(server),
        attachments: AttachmentUploader(storage),
      );

      await repo.saveMember(
        access: orgAdminAccess(),
        member: memberDraft().copyWith(
          profilePhotoUrl: '/data/cache/profile.jpg',
          aadhaarPhotoUrl: '/data/cache/aadhaar.jpg',
        ),
        initialPassword: 'Str0ng-Pass!',
      );

      final payload = server.callsTo('provisionUser').single.payload;
      expect(
        payload['profilePhotoUrl'],
        startsWith('organizations/org-acme/profile-photos/'),
      );
      expect(
        payload['aadhaarPhotoUrl'],
        startsWith('organizations/org-acme/aadhaar-documents/'),
      );
      expect(storage.kinds, [
        AttachmentKind.profilePhoto,
        AttachmentKind.aadhaarDocument,
      ]);
    },
  );

  test(
    'saveMember uploads every extra document and sends the family',
    () async {
      final server = FakeIdentityServer(acmeMemberSeed());
      final storage = _FakeStorage();
      final repo = SqlConnectOrganizationMembersRepository(
        dataSource: FakeMembersDataSource(server),
        accounts: AccountCallables(server),
        attachments: AttachmentUploader(storage),
      );

      await repo.saveMember(
        access: orgAdminAccess(),
        member: memberDraft().copyWith(
          documents: const [
            MemberDocument(
              type: MemberDocumentType.pan,
              url: '/data/cache/pan.jpg',
            ),
            MemberDocument(
              type: MemberDocumentType.other,
              url: '/data/cache/lease.jpg',
              name: 'Lease',
            ),
          ],
          familyMembers: const [
            FamilyMember(
              name: 'Asha',
              relationship: 'Spouse',
              phone: '+91 98765 43210',
            ),
          ],
        ),
        initialPassword: 'Str0ng-Pass!',
      );

      final payload = server.callsTo('provisionUser').single.payload;
      final documents = payload['documents'] as List;
      expect(documents, hasLength(2));
      for (final document in documents.cast<Map>()) {
        expect(
          document['url'],
          startsWith('organizations/org-acme/aadhaar-documents/'),
        );
      }
      expect(documents.first['type'], 'pan');
      expect(documents.last['name'], 'Lease');
      expect((payload['familyMembers'] as List).single, {
        'name': 'Asha',
        'relationship': 'Spouse',
        'phone': '+919876543210',
      });
      expect(
        storage.kinds.where((k) => k == AttachmentKind.aadhaarDocument),
        hasLength(2),
      );
    },
  );

  test('an account saved without either section sends neither key', () async {
    final server = FakeIdentityServer(acmeMemberSeed());
    final repo = SqlConnectOrganizationMembersRepository(
      dataSource: FakeMembersDataSource(server),
      accounts: AccountCallables(server),
    );

    await repo.saveMember(
      access: orgAdminAccess(),
      member: memberDraft(),
      initialPassword: 'Str0ng-Pass!',
    );

    final payload = server.callsTo('provisionUser').single.payload;
    expect(payload.containsKey('documents'), isFalse);
    expect(payload.containsKey('familyMembers'), isFalse);
  });
}
