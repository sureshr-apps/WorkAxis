import 'package:workaxis/core/validation/contact_validators.dart';
import 'package:workaxis/features/employees/domain/models/family_member.dart';
import 'package:workaxis/features/employees/domain/models/member_document.dart';

/// Rules for the optional document and family sections of an account.
///
/// Both sections are optional as a whole, but a row that was started has to be
/// finished: a document needs its file, a relative needs a name and
/// relationship. The limits match the backend (`employeeProfile.ts`).
abstract final class MemberSupplementaryValidator {
  static const maxDocuments = 10;
  static const maxFamilyMembers = 20;

  /// First problem with [documents], or null when they can be saved.
  static String? documents(List<MemberDocument> documents) {
    if (documents.length > maxDocuments) {
      return 'Attach at most $maxDocuments additional documents.';
    }
    for (final document in documents) {
      if (document.url.trim().isEmpty) {
        return 'Attach a photo for every ${document.displayName}, or remove it.';
      }
      if ((document.name?.trim().length ?? 0) > 100) {
        return 'Document labels can be at most 100 characters.';
      }
    }
    return null;
  }

  /// First problem with [members], or null when they can be saved.
  static String? familyMembers(List<FamilyMember> members) {
    if (members.length > maxFamilyMembers) {
      return 'Add at most $maxFamilyMembers family members.';
    }
    for (final member in members) {
      if (member.name.trim().isEmpty) {
        return 'Enter a name for every family member, or remove the row.';
      }
      if (member.relationship.trim().isEmpty) {
        return 'Choose the relationship of ${member.name.trim()}.';
      }
      final phoneError = ContactValidators.optionalPhone(member.phone);
      if (phoneError != null) {
        return '${member.name.trim()}: $phoneError';
      }
    }
    return null;
  }

  /// Drops blank rows and trims text, for saving.
  static List<MemberDocument> normalizedDocuments(
    List<MemberDocument> documents,
  ) => [
    for (final document in documents)
      if (document.url.trim().isNotEmpty)
        MemberDocument(
          type: document.type,
          url: document.url.trim(),
          name: _blankToNull(document.name),
        ),
  ];

  static List<FamilyMember> normalizedFamilyMembers(
    List<FamilyMember> members,
  ) => [
    for (final member in members)
      if (member.name.trim().isNotEmpty)
        FamilyMember(
          name: member.name.trim(),
          relationship: member.relationship.trim(),
          phone: ContactValidators.normalizePhone(member.phone),
        ),
  ];

  static String? _blankToNull(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
