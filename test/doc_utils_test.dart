import 'package:family_vault/features/documents/domain/doc_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 10, 15, 30);

  test('expiry status boundaries', () {
    expect(expiryStatus(null, now), ExpiryStatus.none);
    expect(expiryStatus(DateTime(2026, 12, 9), now), ExpiryStatus.expired);
    expect(expiryStatus(DateTime(2026, 12, 10), now), ExpiryStatus.soon);
    expect(expiryStatus(DateTime(2027, 1, 9), now), ExpiryStatus.soon); // +30
    expect(expiryStatus(DateTime(2027, 1, 10), now), ExpiryStatus.ok); // +31
  });

  test('daysUntil ignores time of day', () {
    expect(daysUntil(DateTime(2026, 12, 11, 0, 1), DateTime(2026, 12, 10, 23, 59)), 1);
  });

  test('normalizeTags trims, de-duplicates and limits', () {
    expect(normalizeTags(' passport, Travel ,PASSPORT;;2027 '), 'passport,Travel,2027');
    expect(normalizeTags('   '), '');
    expect(normalizeTags(List.generate(20, (i) => 't$i').join(',')).split(',').length, 12);
  });

  test('formatBytes', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
  });

  test('mimeFromName and titleFromFileName', () {
    expect(mimeFromName('Scan.PDF'), 'application/pdf');
    expect(mimeFromName('a.jpeg'), 'image/jpeg');
    expect(mimeFromName('a.exe'), isNull);
    expect(titleFromFileName('aadhaar_card_front.jpg'), 'aadhaar card front');
    expect(titleFromFileName('.jpg'), '.jpg');
  });
}
