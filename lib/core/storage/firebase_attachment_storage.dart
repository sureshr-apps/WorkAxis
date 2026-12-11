import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:workaxis/core/errors/validation_exception.dart';
import 'package:workaxis/core/ids/request_ids.dart';
import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/core/storage/attachment_image_compressor.dart';
import 'package:workaxis/core/storage/attachment_storage.dart';
import 'package:workaxis/core/storage/flutter_attachment_image_compressor.dart';

/// Cloud Storage implementation of [AttachmentStorage].
///
/// Objects live at `organizations/{organizationId}/{kind folder}/
/// {optional scoped path segments}/{uuid}.{ext}`. Only that path is persisted;
/// `storage.rules` decide who may read it, and a download URL is requested at
/// display time.
class FirebaseAttachmentStorage
    implements ScopedAttachmentStorage, SessionScoped {
  FirebaseAttachmentStorage({
    required this.bucket,
    FirebaseStorage? storage,
    AttachmentImageCompressor? compressor,
  }) : _injected = storage,
       _compressor = compressor ?? const FlutterAttachmentImageCompressor();

  /// Bucket name without the `gs://` prefix.
  final String bucket;

  final FirebaseStorage? _injected;
  final AttachmentImageCompressor _compressor;

  // Resolved lazily so mocks and tests never touch the Firebase singleton.
  late final FirebaseStorage _storage =
      _injected ?? FirebaseStorage.instanceFor(bucket: 'gs://$bucket');

  static const int _maxCachedUrls = 300;
  static const Duration _urlCacheTtl = Duration(minutes: 45);
  final Map<String, ({String url, DateTime expiresAt})> _urlCache = {};
  final Map<String, Future<String>> _inFlightUrls = {};

  @override
  Future<String> upload({
    required String localPath,
    required String organizationId,
    required AttachmentKind kind,
  }) => uploadScoped(
    localPath: localPath,
    organizationId: organizationId,
    kind: kind,
    pathSegments: const [],
  );

  @override
  Future<String> uploadScoped({
    required String localPath,
    required String organizationId,
    required AttachmentKind kind,
    required List<String> pathSegments,
  }) async {
    final segmentPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
    if (pathSegments.any((segment) => !segmentPattern.hasMatch(segment))) {
      throw ValidationException('The attachment location is invalid.');
    }
    // XFile reads both file paths (Android) and blob URLs (web).
    final file = XFile(localPath);
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw ValidationException('Choose an image before uploading.');
    }

    late final CompressedAttachmentImage image;
    try {
      image = await _compressor.compress(bytes: bytes, kind: kind);
    } on AttachmentImageCompressionException {
      throw ValidationException(
        'This image could not be prepared for upload. Choose another image and try again.',
      );
    }

    // Match the strict `<` limits enforced by storage.rules, after compression
    // has had a chance to bring large camera images under the upload limit.
    if (image.bytes.length >= kind.maxBytes) {
      throw ValidationException(
        'The image is too large. Choose one under ${kind.maxMegabytes} MB.',
      );
    }
    final scopedPath = pathSegments.isEmpty ? '' : '${pathSegments.join('/')}/';
    final path =
        '${AttachmentReference.storagePrefix}$organizationId/'
        '${kind.folder}/$scopedPath${RequestIds.uuidV4()}.${image.extension}';
    await _storage
        .ref(path)
        .putData(image.bytes, SettableMetadata(contentType: image.contentType));
    return path;
  }

  @override
  Future<String> resolveUrl(String reference) {
    if (AttachmentReference.isRemoteUrl(reference)) {
      return Future.value(reference);
    }
    final now = DateTime.now();
    final cached = _urlCache[reference];
    if (cached != null && cached.expiresAt.isAfter(now)) {
      // Refresh LRU insertion order.
      _urlCache.remove(reference);
      _urlCache[reference] = cached;
      return Future.value(cached.url);
    }
    _urlCache.remove(reference);

    final inFlight = _inFlightUrls[reference];
    if (inFlight != null) return inFlight;

    late final Future<String> future;
    future = _storage
        .ref(reference)
        .getDownloadURL()
        .then(
          (url) {
            if (!identical(_inFlightUrls[reference], future)) return url;
            _inFlightUrls.remove(reference);
            if (_urlCache.length >= _maxCachedUrls) {
              _urlCache.remove(_urlCache.keys.first);
            }
            _urlCache[reference] = (
              url: url,
              expiresAt: DateTime.now().add(_urlCacheTtl),
            );
            return url;
          },
          onError: (Object error, StackTrace st) {
            if (identical(_inFlightUrls[reference], future)) {
              _inFlightUrls.remove(reference);
            }
            Error.throwWithStackTrace(error, st);
          },
        );
    _inFlightUrls[reference] = future;
    return future;
  }

  /// Clears cached download URLs (e.g. on sign-out).
  @override
  void reset() {
    _urlCache.clear();
    _inFlightUrls.clear();
  }
}
