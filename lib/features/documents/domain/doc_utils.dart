/// Pure helpers (no Flutter, no I/O) so they are easy to unit-test.

enum ExpiryStatus { none, ok, soon, expired }

const expirySoonDays = 30;

/// Whole calendar days from today to [expiry] (negative once expired).
int daysUntil(DateTime expiry, DateTime now) {
  final a = DateTime(expiry.year, expiry.month, expiry.day);
  final b = DateTime(now.year, now.month, now.day);
  return a.difference(b).inDays;
}

ExpiryStatus expiryStatus(DateTime? expiry, DateTime now) {
  if (expiry == null) return ExpiryStatus.none;
  final days = daysUntil(expiry, now);
  if (days < 0) return ExpiryStatus.expired;
  if (days <= expirySoonDays) return ExpiryStatus.soon;
  return ExpiryStatus.ok;
}

/// "a, b ,A;c" -> "a,b,c" (comma separated, de-duplicated, max 12 tags).
String normalizeTags(String raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final part in raw.split(RegExp(r'[,;]'))) {
    final t = part.trim();
    if (t.isEmpty) continue;
    if (seen.add(t.toLowerCase())) out.add(t);
    if (out.length == 12) break;
  }
  return out.join(',');
}

List<String> splitTags(String stored) =>
    stored.split(',').where((t) => t.trim().isNotEmpty).toList();

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
}

String? mimeFromName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0) return null;
  switch (name.substring(dot + 1).toLowerCase()) {
    case 'pdf':
      return 'application/pdf';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'webp':
      return 'image/webp';
    case 'heic':
    case 'heif':
      return 'image/heic';
  }
  return null;
}

String titleFromFileName(String name) {
  final dot = name.lastIndexOf('.');
  final base = (dot > 0 ? name.substring(0, dot) : name)
      .replaceAll(RegExp(r'[_]+'), ' ')
      .trim();
  return base.isEmpty ? 'Document' : base;
}
