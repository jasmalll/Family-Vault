/// Values stored in sections.type.
abstract final class SectionType {
  static const member = 'member';
  static const custom = 'custom';
  static const bills = 'bills';
}

/// Id of the seeded Bills section (receipts are filed here).
const kBillsSectionId = 'bills';

enum SectionDeleteResult { deleted, notAllowed, notEmpty }
