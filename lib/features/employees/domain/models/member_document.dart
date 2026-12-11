/// Kinds of identity or HR document that can be attached to an account,
/// besides the Aadhaar card (which has its own required fields).
enum MemberDocumentType {
  pan('pan', 'PAN card'),
  passport('passport', 'Passport'),
  drivingLicence('drivingLicence', 'Driving licence'),
  voterId('voterId', 'Voter ID'),
  bankPassbook('bankPassbook', 'Bank passbook'),
  educationCertificate('educationCertificate', 'Education certificate'),
  other('other', 'Other');

  const MemberDocumentType(this.wireName, this.label);

  /// Value stored by the backend (`documents[].type`).
  final String wireName;
  final String label;

  /// Unknown values from newer servers read as [other] instead of failing.
  static MemberDocumentType parse(Object? raw) {
    for (final type in values) {
      if (type.wireName == raw) return type;
    }
    return other;
  }
}

/// One uploaded document. [url] is a local image path while the user is
/// editing and a storage reference once saved.
class MemberDocument {
  const MemberDocument({required this.type, required this.url, this.name});

  final MemberDocumentType type;
  final String url;

  /// Optional label, mainly useful for [MemberDocumentType.other].
  final String? name;

  /// Label shown in lists: the custom name when given, else the type.
  String get displayName {
    final custom = name?.trim();
    return custom == null || custom.isEmpty ? type.label : custom;
  }

  MemberDocument copyWith({MemberDocumentType? type, String? url}) =>
      MemberDocument(type: type ?? this.type, url: url ?? this.url, name: name);

  /// Wire shape of `documents[]`; a blank name is omitted.
  Map<String, Object> toJson() {
    final label = name?.trim();
    return {
      'type': type.wireName,
      'url': url,
      if (label != null && label.isNotEmpty) 'name': label,
    };
  }

  /// Null when the entry has no usable file reference.
  static MemberDocument? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url'];
    if (url is! String || url.isEmpty) return null;
    final name = raw['name'];
    return MemberDocument(
      type: MemberDocumentType.parse(raw['type']),
      url: url,
      name: name is String && name.trim().isNotEmpty ? name : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MemberDocument &&
      other.type == type &&
      other.url == url &&
      other.name == name;

  @override
  int get hashCode => Object.hash(type, url, name);
}
