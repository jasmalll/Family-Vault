/// Values stored in sections.type.
abstract final class SectionType {
  static const member = 'member';
  static const custom = 'custom';
  static const bills = 'bills';
}

enum SectionDeleteResult { deleted, notAllowed, notEmpty }
