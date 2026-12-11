import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/storage/attachment_storage.dart';
import 'package:workaxis/core/storage/attachment_uploader.dart';

class _CountingStorage implements AttachmentStorage {
  final List<String> uploads = [];
  Completer<void>? uploadGate;

  @override
  Future<String> upload({
    required String localPath,
    required String organizationId,
    required AttachmentKind kind,
  }) async {
    uploads.add(localPath);
    final index = uploads.length;
    await uploadGate?.future;
    return 'organizations/$organizationId/${kind.folder}/$index.jpg';
  }

  @override
  Future<String> resolveUrl(String reference) async => 'https://cdn/$reference';
}

void main() {
  group('AttachmentKind limits', () {
    test('organization logos are stored under logo and capped at 2 MB', () {
      expect(AttachmentKind.organizationLogo.folder, 'logo');
      expect(AttachmentKind.organizationLogo.maxBytes, 2 * 1024 * 1024);
    });

    test('other attachments keep the 5 MB limit', () {
      for (final kind in [
        AttachmentKind.profilePhoto,
        AttachmentKind.aadhaarDocument,
        AttachmentKind.returnBill,
      ]) {
        expect(kind.maxBytes, 5 * 1024 * 1024, reason: kind.name);
      }
    });
  });

  group('AttachmentReference', () {
    test('only fresh local paths need uploading', () {
      expect(AttachmentReference.needsUpload(null), isFalse);
      expect(AttachmentReference.needsUpload(''), isFalse);
      expect(
        AttachmentReference.needsUpload('organizations/o1/return-bills/a.jpg'),
        isFalse,
      );
      expect(AttachmentReference.needsUpload('https://x/y.jpg'), isFalse);
      expect(
        AttachmentReference.needsUpload('/data/user/0/cache/p.jpg'),
        isTrue,
      );
      expect(
        AttachmentReference.needsUpload('blob:http://localhost/1'),
        isTrue,
      );
    });
  });

  group('AttachmentUploader', () {
    late _CountingStorage storage;
    late AttachmentUploader uploader;

    setUp(() {
      storage = _CountingStorage();
      uploader = AttachmentUploader(storage);
    });

    test('uploads a local path and returns the stored reference', () async {
      final ref = await uploader.ensureStored(
        '/tmp/bill.jpg',
        organizationId: 'org-1',
        kind: AttachmentKind.returnBill,
      );
      expect(ref, 'organizations/org-1/return-bills/1.jpg');
      expect(storage.uploads, ['/tmp/bill.jpg']);
    });

    test('passes through empty values, stored references and URLs', () async {
      for (final value in [
        null,
        '',
        'organizations/org-1/profile-photos/a.jpg',
        'https://x/y.jpg',
      ]) {
        expect(
          await uploader.ensureStored(
            value,
            organizationId: 'org-1',
            kind: AttachmentKind.profilePhoto,
          ),
          value,
        );
      }
      expect(storage.uploads, isEmpty);
    });

    test('a retried save reuses the earlier upload', () async {
      Future<String?> save() => uploader.ensureStored(
        '/tmp/aadhaar.jpg',
        organizationId: 'org-1',
        kind: AttachmentKind.aadhaarDocument,
      );
      final first = await save();
      final second = await save();
      expect(second, first);
      expect(storage.uploads, hasLength(1));
    });

    test('same local image uses separate destinations', () async {
      Future<String?> upload(String org, AttachmentKind kind) => uploader
          .ensureStored('/tmp/shared.jpg', organizationId: org, kind: kind);
      final urls = await Future.wait([
        upload('org-1', AttachmentKind.profilePhoto),
        upload('org-1', AttachmentKind.aadhaarDocument),
        upload('org-2', AttachmentKind.profilePhoto),
      ]);
      expect(urls, [
        'organizations/org-1/profile-photos/1.jpg',
        'organizations/org-1/aadhaar-documents/2.jpg',
        'organizations/org-2/profile-photos/3.jpg',
      ]);
    });

    test(
      'shares an in-flight upload and discards its cache result after reset',
      () async {
        final gate = storage.uploadGate = Completer<void>();
        Future<String?> upload() => uploader.ensureStored(
          '/tmp/pending.jpg',
          organizationId: 'org-1',
          kind: AttachmentKind.profilePhoto,
        );
        final first = upload();
        final duplicate = upload();
        expect(storage.uploads, hasLength(1));
        uploader.reset();
        gate.complete();
        expect(await first, await duplicate);
        expect(await upload(), 'organizations/org-1/profile-photos/2.jpg');
        expect(storage.uploads, hasLength(2));
      },
    );
  });
}
