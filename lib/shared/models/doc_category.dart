import 'package:flutter/material.dart';

/// Fixed document categories. `key` is what the DB stores in documents.category.
enum DocCategory {
  idProofs('id_proofs', 'ID Proofs', Icons.badge_outlined),
  medical('medical', 'Medical', Icons.medical_services_outlined),
  property('property', 'Property', Icons.home_work_outlined),
  education('education', 'Education', Icons.school_outlined),
  photosPdfs('photos_pdfs', 'Photos / PDFs', Icons.photo_library_outlined),
  other('other', 'Other', Icons.folder_open_outlined);

  const DocCategory(this.key, this.label, this.icon);

  final String key;
  final String label;
  final IconData icon;

  static DocCategory fromKey(String key) => DocCategory.values
      .firstWhere((c) => c.key == key, orElse: () => DocCategory.other);
}
