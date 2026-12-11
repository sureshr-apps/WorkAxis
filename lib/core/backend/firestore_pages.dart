import 'package:cloud_firestore/cloud_firestore.dart';

/// Reads a scoped query in cursor pages while retaining the same ordering.
Stream<List<QueryDocumentSnapshot<T>>> firestorePages<T extends Object?>(
  Query<T> query, {
  required int pageSize,
}) async* {
  QueryDocumentSnapshot<T>? cursor;
  while (true) {
    final page =
        await (cursor == null ? query : query.startAfterDocument(cursor))
            .limit(pageSize)
            .get();
    if (page.docs.isNotEmpty) yield page.docs;
    if (page.docs.length < pageSize) return;
    cursor = page.docs.last;
  }
}
