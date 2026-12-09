import 'dart:typed_data';

import 'package:family_vault/app/theme.dart';
import 'package:family_vault/core/security/auto_lock.dart';
import 'package:family_vault/core/security/password_hasher.dart';
import 'package:family_vault/shared/models/doc_category.dart';
import 'package:family_vault/shared/section_icons.dart';
import 'package:flutter/material.dart' show Brightness;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('constantTimeEquals compares content and length', () {
    expect(PasswordHasher.constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
    expect(PasswordHasher.constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
    expect(PasswordHasher.constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
  });

  test('salts are random and the hash depends on the salt', () async {
    final s1 = PasswordHasher.newSalt();
    final s2 = PasswordHasher.newSalt();
    expect(s1, isNot(equals(s2)));

    final h1 = await PasswordHasher.hash('correct horse', s1);
    final h2 = await PasswordHasher.hash('correct horse', s2);
    expect(h1, isA<Uint8List>());
    expect(h1.length, 32);
    expect(PasswordHasher.constantTimeEquals(h1, h2), isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('same salt and secret give the same hash', () async {
    final salt = PasswordHasher.newSalt();
    final a = await PasswordHasher.hash('123456', salt);
    final b = await PasswordHasher.hash('123456', salt);
    expect(PasswordHasher.constantTimeEquals(a, b), isTrue);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('auto-lock thresholds match the Phase 2 spec', () {
    expect(AutoLockConfig.background, const Duration(seconds: 30));
    expect(AutoLockConfig.idle, const Duration(minutes: 3));
  });

  test('light and dark themes are Material 3', () {
    expect(AppTheme.light.useMaterial3, isTrue);
    expect(AppTheme.dark.useMaterial3, isTrue);
    expect(AppTheme.light.brightness, Brightness.light);
    expect(AppTheme.dark.brightness, Brightness.dark);
  });
  test('document categories map keys and fall back to Other', () {
    expect(DocCategory.fromKey('id_proofs'), DocCategory.idProofs);
    expect(DocCategory.fromKey('photos_pdfs'), DocCategory.photosPdfs);
    expect(DocCategory.fromKey('nope'), DocCategory.other);
    expect(DocCategory.values.length, 6);
  });

  test('section icons resolve for seeded and custom sections', () {
    expect(sectionIcon('member_father', 'person'), isNotNull);
    expect(sectionIcon('bills', 'receipt'), isNotNull);
    expect(sectionIcon('some-uuid', 'unknown-key'), isNotNull);
    expect(kSectionIcons.containsKey('folder'), isTrue);
  });
}
