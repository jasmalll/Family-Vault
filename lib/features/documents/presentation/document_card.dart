import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../shared/models/doc_category.dart';
import '../../../shared/widgets/neu_surface.dart';
import '../application/documents_providers.dart';
import '../domain/doc_utils.dart';
import 'document_actions.dart';
import 'expiry_badge.dart';

class DocumentCard extends ConsumerWidget {
  const DocumentCard({super.key, required this.doc});
  final Document doc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = AppPalette.of(context);
    final t = Theme.of(context).textTheme;
    final tags = splitTags(doc.tags);
    final isPdf = doc.mime == 'application/pdf';
    final kind = isPdf ? 'PDF' : 'Image';

    return NeuSurface(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
      onTap: () => context.push('/doc/${doc.id}'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DocumentThumb(doc: doc),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(doc.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.titleMedium),
                const SizedBox(height: 2),
                Text(
                  '$kind · ${formatBytes(doc.sizeBytes)} · ${DocCategory.fromKey(doc.category).label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodySmall?.copyWith(color: p.textMuted),
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final tag in tags.take(3)) _TagChip(tag),
                      if (tags.length > 3) _TagChip('+${tags.length - 3}'),
                    ],
                  ),
                ],
                if (doc.expiryDate != null) ...[
                  const SizedBox(height: 6),
                  ExpiryBadge(expiry: doc.expiryDate),
                ],
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Document options',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'open') context.push('/doc/${doc.id}');
              if (v == 'edit') editDocument(context, ref, doc);
              if (v == 'delete') confirmDeleteDocument(context, ref, doc);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'open', child: Text('Open')),
              PopupMenuItem(value: 'edit', child: Text('Edit details')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: p.accentSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.w700, color: p.primary)),
    );
  }
}

/// Decrypted thumbnail for images, file-type icon for everything else.
class DocumentThumb extends ConsumerWidget {
  const DocumentThumb({super.key, required this.doc, this.size = 64});
  final Document doc;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = AppPalette.of(context);
    final isPdf = doc.mime == 'application/pdf';
    final thumbPath = doc.thumbEncPath;

    Widget fallback() => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: p.accentSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(
            isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
            color: p.primary,
            size: size * 0.45,
          ),
        );

    if (thumbPath == null) return fallback();

    final async = ref.watch(thumbnailProvider(
        (id: doc.id, thumbPath: thumbPath, wrappedKey: doc.wrappedKey)));
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: size,
        height: size,
        child: async.when(
          data: (bytes) => bytes == null
              ? fallback()
              : Image.memory(bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => fallback()),
          loading: () => ColoredBox(color: p.accentSoft),
          error: (_, _) => fallback(),
        ),
      ),
    );
  }
}
