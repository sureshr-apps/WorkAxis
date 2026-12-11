/// Relationships offered in the editor; the backend accepts any short text,
/// so a value outside this list (from another client) still displays.
const familyRelationships = <String>[
  'Spouse',
  'Father',
  'Mother',
  'Son',
  'Daughter',
  'Brother',
  'Sister',
  'Other',
];

/// A relative recorded for HR purposes. The whole section is optional.
class FamilyMember {
  const FamilyMember({
    required this.name,
    required this.relationship,
    this.phone,
  });

  final String name;
  final String relationship;
  final String? phone;

  /// Wire shape of `familyMembers[]`; a blank phone is omitted.
  Map<String, Object> toJson() {
    final number = phone?.trim();
    return {
      'name': name,
      'relationship': relationship,
      if (number != null && number.isNotEmpty) 'phone': number,
    };
  }

  /// Null when the entry has no name or relationship.
  static FamilyMember? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final relationship = raw['relationship'];
    if (name is! String || name.isEmpty) return null;
    if (relationship is! String || relationship.isEmpty) return null;
    final phone = raw['phone'];
    return FamilyMember(
      name: name,
      relationship: relationship,
      phone: phone is String && phone.isNotEmpty ? phone : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FamilyMember &&
      other.name == name &&
      other.relationship == relationship &&
      other.phone == phone;

  @override
  int get hashCode => Object.hash(name, relationship, phone);
}
