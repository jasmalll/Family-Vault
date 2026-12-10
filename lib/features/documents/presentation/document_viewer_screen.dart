import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pdfx/pdfx.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/temp_cleaner.dart';
import '../../../shared/widgets/empty_state.dart';
import '../application/documents_providers.dart';
import 'document_actions.dart';

/// Decrypts in memory and shows the document. FLAG_SECURE stays on for the
/// whole app (set in MainActivity), so screenshots and recents are blocked.
class DocumentViewerScreen extends ConsumerStatefulWidget {
  const DocumentViewerScreen({super.key, required this.documentId});
  final String documentId;

  @override
  ConsumerState<DocumentViewerScreen> createState() =>
      _DocumentViewerScreenState();
}

class _DocumentViewerScreenState extends ConsumerState<DocumentViewerScreen> {
  late final DateTime _openedAt =
      DateTime.now().subtract(const Duration(seconds: 2));

  @override
  void dispose() {
    // The PDF renderer may stage a temporary copy in the cache directory.
    // Closing the viewer (or the vault locking, which closes it) removes it.
    TempCleaner.sweepSince(_openedAt);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final docAsync = ref.watch(documentProvider(widget.documentId));
    final doc = docAsync.value;

    if (doc == null) {
      return Scaffold(
        appBar: AppBar(scrolledUnderElevation: 0),
        body: docAsync.isLoading
            ? const Center(child: CircularProgressIndicator())
            : const EmptyState(
                icon: Icons.description_outlined,
                title: 'Document not found',
                message: 'It may have been deleted.',
              ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        centerTitle: false,
        title: Text(doc.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Edit details',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => editDocument(context, ref, doc),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final deleted = await confirmDeleteDocument(context, ref, doc);
              if (deleted && context.mounted && context.canPop()) context.pop();
            },
          ),
        ],
      ),
      body: _ViewerBody(doc: doc),
    );
  }
}

class _ViewerBody extends ConsumerWidget {
  const _ViewerBody({required this.doc});
  final Document doc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(documentBytesProvider(
        (id: doc.id, encPath: doc.encPath, wrappedKey: doc.wrappedKey)));

    return bytes.when(
      loading: () => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Decrypting…'),
          ],
        ),
      ),
      error: (_, _) => const EmptyState(
        icon: Icons.lock_outline,
        title: 'Could not open this document',
        message: 'The encrypted file is missing or damaged.',
      ),
      data: (data) => doc.mime == 'application/pdf'
          ? _PdfBody(bytes: data)
          : _ImageBody(bytes: data),
    );
  }
}

class _ImageBody extends StatelessWidget {
  const _ImageBody({required this.bytes});
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      minScale: 1,
      maxScale: 8,
      child: Center(
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const EmptyState(
            icon: Icons.broken_image_outlined,
            title: 'Cannot display this image',
            message: 'This image format is not supported on this device.',
          ),
        ),
      ),
    );
  }
}

class _PdfBody extends StatefulWidget {
  const _PdfBody({required this.bytes});
  final Uint8List bytes;

  @override
  State<_PdfBody> createState() => _PdfBodyState();
}

class _PdfBodyState extends State<_PdfBody> {
  late final PdfControllerPinch _controller = PdfControllerPinch(
    document: PdfDocument.openData(widget.bytes),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Stack(
      children: [
        PdfViewPinch(controller: _controller),
        Positioned(
          bottom: 16,
          left: 0,
          right: 0,
          child: Center(
            child: PdfPageNumber(
              controller: _controller,
              builder: (_, loadingState, page, pagesCount) => Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: p.card.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: p.fieldBorder),
                ),
                child: Text(
                  '$page / ${pagesCount ?? 0}',
                  style: TextStyle(
                      color: p.text, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
