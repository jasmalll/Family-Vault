import 'package:flutter/material.dart';

/// Icons a user can pick for a custom section (stored by key in sections.icon).
const Map<String, IconData> kSectionIcons = {
  'folder': Icons.folder_outlined,
  'home': Icons.home_outlined,
  'vehicle': Icons.directions_car_outlined,
  'school': Icons.school_outlined,
  'work': Icons.work_outline,
  'pets': Icons.pets_outlined,
  'heart': Icons.favorite_border,
  'medical': Icons.medical_services_outlined,
  'savings': Icons.savings_outlined,
  'travel': Icons.flight_outlined,
  'legal': Icons.gavel_outlined,
  'shield': Icons.shield_outlined,
};

/// Resolves the icon for any section: seeded members get a dedicated avatar,
/// Bills gets a receipt, custom sections use their chosen key.
IconData sectionIcon(String id, String iconKey) {
  switch (id) {
    case 'member_father':
      return Icons.man;
    case 'member_mother':
      return Icons.woman;
    case 'member_brother1':
    case 'member_brother2':
      return Icons.boy;
    case 'bills':
      return Icons.receipt_long_outlined;
  }
  return kSectionIcons[iconKey] ?? Icons.folder_outlined;
}
