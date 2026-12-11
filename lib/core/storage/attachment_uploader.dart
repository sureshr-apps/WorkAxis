import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/core/storage/attachment_storage.dart';

typedef _UploadKey = ({
  String organizationId,
  AttachmentKind kind,
  String path,
});

/// Reuses uploads of a freshly picked image within the same destination.
///
/// A save can fail after the upload (for example the account callable is
/// rejected). The user retries the same draft, so the uploaded reference is
/// remembered per local path instead of storing a duplicate file each time.
class AttachmentUploader implements SessionScoped {
  AttachmentUploader(this._storage);

  static const int _maxCached = 100;
  final AttachmentStorage _storage;
  final Map<_UploadKey, String> _uploaded = {};
  final Map<_UploadKey, Future<String>> _inFlight = {};

  /// Returns [value] unchanged when it is empty or already a stored reference
  /// or URL; otherwise uploads the local file and returns its reference.
  Future<String?> ensureStored(
    String? value, {
    required String organizationId,
    required AttachmentKind kind,
  }) async {
    if (!AttachmentReference.needsUpload(value)) return value;
    final key = (organizationId: organizationId, kind: kind, path: value!);
    final cached = _uploaded[key];
    if (cached != null) return cached;
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final upload = Future.sync(
      () => _storage.upload(
        localPath: key.path,
        organizationId: key.organizationId,
        kind: key.kind,
      ),
    );
    _inFlight[key] = upload;
    try {
      final reference = await upload;
      if (identical(_inFlight[key], upload)) {
        if (_uploaded.length >= _maxCached) {
          _uploaded.remove(_uploaded.keys.first);
        }
        _uploaded[key] = reference;
      }
      return reference;
    } finally {
      if (identical(_inFlight[key], upload)) _inFlight.remove(key);
    }
  }

  /// Clears cached upload mappings (e.g. on sign-out).
  @override
  void reset() {
    _uploaded.clear();
    _inFlight.clear();
  }
}
