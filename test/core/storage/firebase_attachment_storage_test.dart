import 'dart:async';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/storage/firebase_attachment_storage.dart';

class _Storage extends Fake implements FirebaseStorage {
  final downloads = <Completer<String>>[];

  @override
  Reference ref([String? path]) => _Reference(this);
}

class _Reference extends Fake implements Reference {
  _Reference(this.storage);

  @override
  final _Storage storage;

  @override
  Future<String> getDownloadURL() {
    final download = Completer<String>();
    storage.downloads.add(download);
    return download.future;
  }
}

void main() {
  test(
    'an old download cannot replace or clear a new session lookup',
    () async {
      final storage = _Storage();
      final attachments = FirebaseAttachmentStorage(
        bucket: 'test',
        storage: storage,
      );
      const reference = 'organizations/one/return-bills/bill.jpg';
      final old = attachments.resolveUrl(reference);
      attachments.reset();
      final current = attachments.resolveUrl(reference);
      storage.downloads.first.complete('old');
      expect(await old, 'old');
      expect(attachments.resolveUrl(reference), same(current));
      storage.downloads.last.complete('current');
      expect(await current, 'current');
      expect(await attachments.resolveUrl(reference), 'current');
      expect(storage.downloads, hasLength(2));
    },
  );
}
