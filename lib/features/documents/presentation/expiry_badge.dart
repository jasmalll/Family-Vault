import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../domain/doc_utils.dart';

/// Highlights documents that expire within 30 days or have already expired.
class ExpiryBadge extends StatelessWidget {
  const ExpiryBadge({super.key, required this.expiry, DateTime? now})
      : _now = now;

  final DateTime? expiry;
  final DateTime? _now;

  @override
  Widget build(BuildContext context) {
    final e = expiry;
    if (e == null) return const SizedBox.shrink();
    final now = _now ?? DateTime.now();
    final status = expiryStatus(e, now);
    final days = daysUntil(e, now);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;

    var fg = scheme.onSurfaceVariant;
    var label = '';
    var icon = Icons.event_outlined;
    switch (status) {
      case ExpiryStatus.expired:
        fg = scheme.error;
        label = days == -1 ? 'Expired yesterday' : 'Expired ${-days} days ago';
        icon = Icons.error_outline;
      case ExpiryStatus.soon:
        fg = dark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00);
        label = days == 0
            ? 'Expires today'
            : days == 1
                ? 'Expires tomorrow'
                : 'Expires in $days days';
        icon = Icons.schedule;
      case ExpiryStatus.ok:
      case ExpiryStatus.none:
        label = 'Expires ${DateFormat('d MMM yyyy').format(e)}';
    }

    final highlight = status == ExpiryStatus.expired || status == ExpiryStatus.soon;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: highlight ? fg.withValues(alpha: 0.14) : Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        border: highlight ? Border.all(color: fg.withValues(alpha: 0.5)) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
