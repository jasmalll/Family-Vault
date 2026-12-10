import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/database/section_types.dart';
import '../../../shared/models/doc_category.dart';
import '../../auth/application/auth_controller.dart';
import '../../documents/application/document_service.dart';
import '../../documents/data/document_picker.dart';
import '../../documents/domain/doc_utils.dart';
import '../domain/bill_logic.dart';

class BillDraft {
  const BillDraft({
    required this.title,
    required this.amountPaise,
    required this.dueDate,
    required this.recurrence,
    required this.tags,
    this.newReceipt,
    this.removeReceipt = false,
  });

  final String title;
  final int amountPaise;
  final DateTime dueDate;
  final Recurrence recurrence;
  final String tags;
  final StagedDocument? newReceipt; // already encrypted, not yet saved
  final bool removeReceipt;
}

class BillService {
  BillService(this._ref);
  final Ref _ref;

  void _requireUnlocked() {
    if (_ref.read(authControllerProvider) != AuthStage.unlocked) {
      throw const ImportException('The vault is locked.');
    }
  }

  Future<AppDatabase> _db() => _ref.read(databaseProvider.future);
  DocumentService get _docs => _ref.read(documentServiceProvider);

  Future<void> save(BillDraft d, {Bill? existing}) async {
    _requireUnlocked();
    final db = await _db();
    final tags = normalizeTags(d.tags);

    final oldReceipt = existing?.receiptDocumentId == null
        ? null
        : await db.getDocument(existing!.receiptDocumentId!);
    String? receiptId = existing?.receiptDocumentId;
    String? newReceiptId;

    if (d.newReceipt != null) {
      try {
        await _docs.commit(
          d.newReceipt!,
          DocumentDraft(
            title: 'Receipt: ${d.title}',
            category: DocCategory.other.key,
            tags: '',
            expiry: null,
            sectionId: kBillsSectionId,
          ),
        );
      } catch (_) {
        await _docs.discard(d.newReceipt!);
        rethrow;
      }
      newReceiptId = d.newReceipt!.id;
      receiptId = newReceiptId;
    } else if (d.removeReceipt) {
      receiptId = null;
    }

    try {
      final due = dateOnly(d.dueDate);
      if (existing == null) {
        await db.insertBill(BillMetaCompanion.insert(
          id: const Uuid().v4(),
          title: d.title,
          amountPaise: d.amountPaise,
          dueDate: due,
          recurrence: Value(d.recurrence.key),
          tags: Value(tags),
          receiptDocumentId: Value(receiptId),
        ));
      } else {
        await db.updateBill(
          existing.id,
          BillMetaCompanion(
            title: Value(d.title),
            amountPaise: Value(d.amountPaise),
            dueDate: Value(due),
            recurrence: Value(d.recurrence.key),
            tags: Value(tags),
            receiptDocumentId: Value(receiptId),
          ),
        );
      }
    } catch (_) {
      // Do not leave an orphaned receipt behind.
      if (newReceiptId != null) {
        final doc = await db.getDocument(newReceiptId);
        if (doc != null) await _docs.delete(doc);
      }
      rethrow;
    }

    if (oldReceipt != null && oldReceipt.id != receiptId) {
      await _docs.delete(oldReceipt);
    }
  }

  Future<void> setPaid(Bill bill, bool paid) async {
    _requireUnlocked();
    await (await _db()).setBillPaid(bill.id, paid);
  }

  /// Creates the next cycle. Returns false if it already exists (or the bill
  /// does not repeat), so toggling Paid twice never duplicates it.
  Future<bool> scheduleNext(Bill bill) async {
    _requireUnlocked();
    final r = Recurrence.fromKey(bill.recurrence);
    if (r == Recurrence.none) return false;
    final db = await _db();
    final due = nextDueDate(bill.dueDate, r);
    if (await db.unpaidBillExists(
        title: bill.title, dueDate: due, recurrence: r.key)) {
      return false;
    }
    await db.insertBill(BillMetaCompanion.insert(
      id: const Uuid().v4(),
      title: bill.title,
      amountPaise: bill.amountPaise,
      dueDate: due,
      recurrence: Value(r.key),
      tags: Value(bill.tags),
    ));
    return true;
  }

  Future<void> delete(Bill bill) async {
    _requireUnlocked();
    final db = await _db();
    final receipt = bill.receiptDocumentId == null
        ? null
        : await db.getDocument(bill.receiptDocumentId!);
    await db.deleteBillRow(bill.id);
    if (receipt != null) await _docs.delete(receipt);
  }
}

final billServiceProvider = Provider<BillService>((ref) => BillService(ref));
